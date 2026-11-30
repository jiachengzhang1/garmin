package store

import (
	"context"
	"errors"
	"fmt"
	"strconv"
	"time"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/feature/dynamodb/attributevalue"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb/types"
)

// Dynamo is the DynamoDB Store. Everything lives in one small table keyed by
// "pk", with a "ttl" attribute (epoch seconds) DynamoDB uses to expire items.
type Dynamo struct {
	Client *dynamodb.Client
	Table  string
	Now    func() time.Time
}

const (
	pkDevicePrefix = "device#"
	pkPairing      = "pairing"
	pkTokens       = "tokens"
)

func key(pk string) map[string]types.AttributeValue {
	return map[string]types.AttributeValue{"pk": &types.AttributeValueMemberS{Value: pk}}
}

func isCondFail(err error) bool {
	var cf *types.ConditionalCheckFailedException
	return errors.As(err, &cf)
}

func (d *Dynamo) now() time.Time {
	if d.Now != nil {
		return d.Now()
	}
	return time.Now()
}

func (d *Dynamo) put(ctx context.Context, pk string, v any, ttl time.Time, cond *string, vals map[string]types.AttributeValue) error {
	item, err := attributevalue.MarshalMap(v)
	if err != nil {
		return fmt.Errorf("marshal %s: %w", pk, err)
	}
	item["pk"] = &types.AttributeValueMemberS{Value: pk}
	if !ttl.IsZero() {
		item["ttl"] = &types.AttributeValueMemberN{Value: strconv.FormatInt(ttl.Unix(), 10)}
	}
	_, err = d.Client.PutItem(ctx, &dynamodb.PutItemInput{
		TableName: aws.String(d.Table), Item: item,
		ConditionExpression: cond, ExpressionAttributeValues: vals,
	})
	if err != nil && isCondFail(err) {
		return ErrConflict
	}
	return err
}

func (d *Dynamo) get(ctx context.Context, pk string, out any) (bool, error) {
	res, err := d.Client.GetItem(ctx, &dynamodb.GetItemInput{
		TableName: aws.String(d.Table), Key: key(pk), ConsistentRead: aws.Bool(true),
	})
	if err != nil {
		return false, fmt.Errorf("get %s: %w", pk, err)
	}
	if res.Item == nil {
		return false, nil
	}
	return true, attributevalue.UnmarshalMap(res.Item, out)
}

func (d *Dynamo) del(ctx context.Context, pk string, cond *string) error {
	_, err := d.Client.DeleteItem(ctx, &dynamodb.DeleteItemInput{
		TableName: aws.String(d.Table), Key: key(pk), ConditionExpression: cond,
	})
	if err != nil && isCondFail(err) {
		return ErrConflict
	}
	return err
}

// PutDevice implements Store.
func (d *Dynamo) PutDevice(ctx context.Context, dev Device) error {
	return d.put(ctx, pkDevicePrefix+dev.ID, dev, time.Time{}, nil, nil)
}

// GetDevice implements Store.
func (d *Dynamo) GetDevice(ctx context.Context, id string) (*Device, error) {
	var dev Device
	ok, err := d.get(ctx, pkDevicePrefix+id, &dev)
	if !ok || err != nil {
		return nil, err
	}
	return &dev, nil
}

// ListDevices implements Store.
func (d *Dynamo) ListDevices(ctx context.Context) ([]Device, error) {
	var out []Device
	p := dynamodb.NewScanPaginator(d.Client, &dynamodb.ScanInput{
		TableName:                 aws.String(d.Table),
		FilterExpression:          aws.String("begins_with(pk, :p)"),
		ExpressionAttributeValues: map[string]types.AttributeValue{":p": &types.AttributeValueMemberS{Value: pkDevicePrefix}},
	})
	for p.HasMorePages() {
		page, err := p.NextPage(ctx)
		if err != nil {
			return nil, fmt.Errorf("scan devices: %w", err)
		}
		for _, it := range page.Items {
			var dev Device
			if err := attributevalue.UnmarshalMap(it, &dev); err != nil {
				return nil, err
			}
			out = append(out, dev)
		}
	}
	return out, nil
}

// DeleteDevice implements Store.
func (d *Dynamo) DeleteDevice(ctx context.Context, id string) error {
	err := d.del(ctx, pkDevicePrefix+id, aws.String("attribute_exists(pk)"))
	if errors.Is(err, ErrConflict) {
		return ErrNotFound
	}
	return err
}

// PutPairing implements Store.
func (d *Dynamo) PutPairing(ctx context.Context, p Pairing) error {
	return d.put(ctx, pkPairing, p, p.ExpiresAt, nil, nil)
}

// GetPairing implements Store.
func (d *Dynamo) GetPairing(ctx context.Context) (*Pairing, error) {
	var p Pairing
	ok, err := d.get(ctx, pkPairing, &p)
	if !ok || err != nil {
		return nil, err
	}
	return &p, nil
}

// AddPairingAttempt implements Store.
func (d *Dynamo) AddPairingAttempt(ctx context.Context, max int) error {
	_, err := d.Client.UpdateItem(ctx, &dynamodb.UpdateItemInput{
		TableName:           aws.String(d.Table),
		Key:                 key(pkPairing),
		UpdateExpression:    aws.String("SET attempts = attempts + :one"),
		ConditionExpression: aws.String("attribute_exists(pk) AND attempts < :max"),
		ExpressionAttributeValues: map[string]types.AttributeValue{
			":one": &types.AttributeValueMemberN{Value: "1"},
			":max": &types.AttributeValueMemberN{Value: strconv.Itoa(max)},
		},
	})
	if err == nil {
		return nil
	}
	if !isCondFail(err) {
		return fmt.Errorf("pairing attempt: %w", err)
	}
	p, gerr := d.GetPairing(ctx)
	if gerr != nil {
		return gerr
	}
	if p == nil {
		return ErrConflict
	}
	// Limit reached: throw the code away, but only THAT code: a fresh code
	// issued a moment ago has attempts = 0 and must survive.
	_, _ = d.Client.DeleteItem(ctx, &dynamodb.DeleteItemInput{
		TableName: aws.String(d.Table), Key: key(pkPairing),
		ConditionExpression:       aws.String("attempts >= :max"),
		ExpressionAttributeValues: map[string]types.AttributeValue{":max": &types.AttributeValueMemberN{Value: strconv.Itoa(max)}},
	})
	return ErrLocked
}

// ConsumePairing implements Store.
func (d *Dynamo) ConsumePairing(ctx context.Context) error {
	return d.del(ctx, pkPairing, aws.String("attribute_exists(pk)"))
}

// UseNonce implements Store.
func (d *Dynamo) UseNonce(ctx context.Context, deviceID, nonce string, keepUntil time.Time) (bool, error) {
	// DynamoDB deletes expired items lazily, so also treat an expired record as free.
	_, err := d.Client.PutItem(ctx, &dynamodb.PutItemInput{
		TableName: aws.String(d.Table),
		Item: map[string]types.AttributeValue{
			"pk":  &types.AttributeValueMemberS{Value: "nonce#" + deviceID + "#" + nonce},
			"ttl": &types.AttributeValueMemberN{Value: strconv.FormatInt(keepUntil.Unix(), 10)},
		},
		ConditionExpression:      aws.String("attribute_not_exists(pk) OR #t < :now"),
		ExpressionAttributeNames: map[string]string{"#t": "ttl"},
		ExpressionAttributeValues: map[string]types.AttributeValue{
			":now": &types.AttributeValueMemberN{Value: strconv.FormatInt(d.now().Unix(), 10)},
		},
	})
	if err != nil {
		if isCondFail(err) {
			return false, nil
		}
		return false, fmt.Errorf("use nonce: %w", err)
	}
	return true, nil
}

// Incr implements Store.
func (d *Dynamo) Incr(ctx context.Context, k string, keepUntil time.Time) (int, error) {
	res, err := d.Client.UpdateItem(ctx, &dynamodb.UpdateItemInput{
		TableName:                aws.String(d.Table),
		Key:                      key("ctr#" + k),
		UpdateExpression:         aws.String("ADD n :one SET #t = :ttl"),
		ExpressionAttributeNames: map[string]string{"#t": "ttl"},
		ExpressionAttributeValues: map[string]types.AttributeValue{
			":one": &types.AttributeValueMemberN{Value: "1"},
			":ttl": &types.AttributeValueMemberN{Value: strconv.FormatInt(keepUntil.Unix(), 10)},
		},
		ReturnValues: types.ReturnValueUpdatedNew,
	})
	if err != nil {
		return 0, fmt.Errorf("incr: %w", err)
	}
	var out struct {
		N int `dynamodbav:"n"`
	}
	if err := attributevalue.UnmarshalMap(res.Attributes, &out); err != nil {
		return 0, err
	}
	return out.N, nil
}

// PutJob implements Store.
func (d *Dynamo) PutJob(ctx context.Context, j Job) error {
	return d.put(ctx, "job#"+j.ID, j, j.CreatedAt.Add(JobTTL), nil, nil)
}

// GetJob implements Store.
func (d *Dynamo) GetJob(ctx context.Context, id string) (*Job, error) {
	var j Job
	ok, err := d.get(ctx, "job#"+id, &j)
	if !ok || err != nil {
		return nil, err
	}
	return &j, nil
}

// ClaimJob implements Store.
func (d *Dynamo) ClaimJob(ctx context.Context, id string, at time.Time) error {
	_, err := d.Client.UpdateItem(ctx, &dynamodb.UpdateItemInput{
		TableName:                aws.String(d.Table),
		Key:                      key("job#" + id),
		UpdateExpression:         aws.String("SET #s = :to, updated = :at"),
		ConditionExpression:      aws.String("#s = :from"),
		ExpressionAttributeNames: map[string]string{"#s": "state"},
		ExpressionAttributeValues: map[string]types.AttributeValue{
			":to":   &types.AttributeValueMemberS{Value: JobWaking},
			":from": &types.AttributeValueMemberS{Value: JobQueued},
			":at":   &types.AttributeValueMemberS{Value: at.UTC().Format(time.RFC3339Nano)},
		},
	})
	if err != nil && isCondFail(err) {
		return ErrConflict
	}
	return err
}

// AcquireLease implements Store.
func (d *Dynamo) AcquireLease(ctx context.Context, name string, until time.Time) (bool, error) {
	_, err := d.Client.PutItem(ctx, &dynamodb.PutItemInput{
		TableName: aws.String(d.Table),
		Item: map[string]types.AttributeValue{
			"pk":  &types.AttributeValueMemberS{Value: "lease#" + name},
			"ttl": &types.AttributeValueMemberN{Value: strconv.FormatInt(until.Unix(), 10)},
		},
		ConditionExpression:      aws.String("attribute_not_exists(pk) OR #t < :now"),
		ExpressionAttributeNames: map[string]string{"#t": "ttl"},
		ExpressionAttributeValues: map[string]types.AttributeValue{
			":now": &types.AttributeValueMemberN{Value: strconv.FormatInt(d.now().Unix(), 10)},
		},
	})
	if err != nil {
		if isCondFail(err) {
			return false, nil
		}
		return false, fmt.Errorf("lease: %w", err)
	}
	return true, nil
}

// GetTokens implements Store.
func (d *Dynamo) GetTokens(ctx context.Context) (*SealedTokens, error) {
	var t SealedTokens
	ok, err := d.get(ctx, pkTokens, &t)
	if !ok || err != nil {
		return nil, err
	}
	return &t, nil
}

// PutTokens implements Store.
func (d *Dynamo) PutTokens(ctx context.Context, sealed []byte, expectVersion int) error {
	t := SealedTokens{Sealed: sealed, Version: expectVersion + 1}
	if expectVersion == 0 {
		return d.put(ctx, pkTokens, t, time.Time{}, aws.String("attribute_not_exists(pk)"), nil)
	}
	return d.put(ctx, pkTokens, t, time.Time{}, aws.String("ver = :v"),
		map[string]types.AttributeValue{":v": &types.AttributeValueMemberN{Value: strconv.Itoa(expectVersion)}})
}

// GetBlob implements Store.
func (d *Dynamo) GetBlob(ctx context.Context, k string) ([]byte, error) {
	var b struct {
		B []byte `dynamodbav:"b"`
	}
	ok, err := d.get(ctx, "blob#"+k, &b)
	if !ok || err != nil {
		return nil, err
	}
	return b.B, nil
}

// PutBlob implements Store.
func (d *Dynamo) PutBlob(ctx context.Context, k string, b []byte) error {
	return d.put(ctx, "blob#"+k, struct {
		B []byte `dynamodbav:"b"`
	}{b}, time.Time{}, nil, nil)
}
