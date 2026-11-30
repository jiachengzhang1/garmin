// Package app wires the pieces together from environment variables, for the
// Lambda functions and the admin tool.
package app

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"os"
	"strings"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
	"github.com/aws/aws-sdk-go-v2/service/kms"
	"github.com/aws/aws-sdk-go-v2/service/lambda"
	"github.com/aws/aws-sdk-go-v2/service/lambda/types"
	"github.com/aws/aws-sdk-go-v2/service/secretsmanager"
	"github.com/aws/aws-sdk-go-v2/service/sns"

	"tesla-remote/server/internal/features"
	"tesla-remote/server/internal/notify"
	"tesla-remote/server/internal/seal"
	"tesla-remote/server/internal/store"
	"tesla-remote/server/internal/tesla"
)

// Config comes from environment variables (set by Terraform).
type Config struct {
	Table         string // TABLE_NAME
	KMSKeyID      string // KMS_KEY_ID
	SecretARN     string // SECRET_ARN: {"client_secret": "...", "private_key_pem": "..."}
	WorkerFunc    string // WORKER_FUNCTION
	AlertTopicARN string // ALERT_TOPIC_ARN
	ClientID      string // TESLA_CLIENT_ID
	VIN           string // TESLA_VIN
	FleetBaseURL  string // FLEET_BASE_URL
	Domain        string // TESLA_KEY_DOMAIN (where Tesla reads the public key), else APP_DOMAIN
	PublicKeyPEM  []byte // PUBLIC_KEY_PEM (API function only)
	Features      features.Set
}

func env(k string) string { return strings.TrimSpace(os.Getenv(k)) }

// keyDomain is the partner domain registered with Tesla: a separate key page
// (TESLA_KEY_DOMAIN) when set, else the API's own domain.
func keyDomain() string {
	if d := env("TESLA_KEY_DOMAIN"); d != "" {
		return d
	}
	return env("APP_DOMAIN")
}

// LoadConfig reads and checks the environment.
func LoadConfig() (Config, error) {
	fs, err := features.Parse(env("FEATURES"))
	if err != nil {
		return Config{}, err
	}
	c := Config{
		Table: env("TABLE_NAME"), KMSKeyID: env("KMS_KEY_ID"), SecretARN: env("SECRET_ARN"),
		WorkerFunc: env("WORKER_FUNCTION"), AlertTopicARN: env("ALERT_TOPIC_ARN"),
		ClientID: env("TESLA_CLIENT_ID"), VIN: strings.ToUpper(env("TESLA_VIN")),
		FleetBaseURL: env("FLEET_BASE_URL"), Domain: keyDomain(), Features: fs,
	}
	if pk := os.Getenv("PUBLIC_KEY_PEM"); pk != "" {
		if err := tesla.ValidatePublicKeyPEM([]byte(pk)); err != nil {
			return c, err
		}
		c.PublicKeyPEM = []byte(pk)
	}
	if c.FleetBaseURL == "" {
		c.FleetBaseURL = "https://fleet-api.prd.na.vn.cloud.tesla.com"
	}
	var missing []string
	for k, v := range map[string]string{"TABLE_NAME": c.Table, "KMS_KEY_ID": c.KMSKeyID, "TESLA_CLIENT_ID": c.ClientID, "TESLA_VIN": c.VIN} {
		if v == "" {
			missing = append(missing, k)
		}
	}
	if len(missing) > 0 {
		return c, fmt.Errorf("missing env: %s", strings.Join(missing, ", "))
	}
	return c, nil
}

// Deps are the shared live components.
type Deps struct {
	Config   Config
	AWS      aws.Config
	Store    store.Store
	Sealer   seal.Sealer
	Tokens   *tesla.TokenManager
	Notifier notify.Notifier
	Log      *slog.Logger
}

// Logger is JSON logging for CloudWatch.
func Logger() *slog.Logger { return slog.New(slog.NewJSONHandler(os.Stdout, nil)) }

// Build creates the AWS clients and shared components.
func Build(ctx context.Context) (*Deps, error) {
	cfg, err := LoadConfig()
	if err != nil {
		return nil, err
	}
	awsCfg, err := config.LoadDefaultConfig(ctx)
	if err != nil {
		return nil, fmt.Errorf("aws config: %w", err)
	}
	log := Logger()
	d := &Deps{Config: cfg, AWS: awsCfg, Log: log}
	d.Store = &store.Dynamo{Client: dynamodb.NewFromConfig(awsCfg), Table: cfg.Table}
	d.Sealer = seal.KMS{Client: kms.NewFromConfig(awsCfg), KeyID: cfg.KMSKeyID}
	d.Tokens = &tesla.TokenManager{Store: d.Store, Sealer: d.Sealer,
		OAuth: &tesla.OAuthClient{ClientID: cfg.ClientID, Audience: cfg.FleetBaseURL}}
	if cfg.AlertTopicARN != "" {
		d.Notifier = notify.SNS{Client: sns.NewFromConfig(awsCfg), TopicARN: cfg.AlertTopicARN}
	} else {
		d.Notifier = notify.Log{Logger: log}
	}
	return d, nil
}

// Secrets held in Secrets Manager.
type Secrets struct {
	ClientSecret  string `json:"client_secret"`
	PrivateKeyPEM string `json:"private_key_pem"`
}

// LoadSecrets reads the Tesla client secret and car private key.
func (d *Deps) LoadSecrets(ctx context.Context) (Secrets, error) {
	if d.Config.SecretARN == "" {
		return Secrets{}, errors.New("SECRET_ARN not set")
	}
	out, err := secretsmanager.NewFromConfig(d.AWS).GetSecretValue(ctx, &secretsmanager.GetSecretValueInput{SecretId: aws.String(d.Config.SecretARN)})
	if err != nil {
		return Secrets{}, fmt.Errorf("read secret: %w", err)
	}
	var s Secrets
	if out.SecretString == nil {
		return s, errors.New("secret is empty: run `admin put-secrets`")
	}
	if err := json.Unmarshal([]byte(*out.SecretString), &s); err != nil {
		return s, fmt.Errorf("secret format: %w", err)
	}
	return s, nil
}

// PutSecrets writes the secret (admin only).
func (d *Deps) PutSecrets(ctx context.Context, s Secrets) error {
	b, err := json.Marshal(s) //nolint:gosec // intentionally stored in Secrets Manager
	if err != nil {
		return err
	}
	_, err = secretsmanager.NewFromConfig(d.AWS).PutSecretValue(ctx, &secretsmanager.PutSecretValueInput{
		SecretId: aws.String(d.Config.SecretARN), SecretString: aws.String(string(b)),
	})
	return err
}

// Fleet returns the real car. withKey=false for code that never signs
// commands (the API function), so it never needs to read the private key.
func (d *Deps) Fleet(ctx context.Context, withKey bool) (*tesla.Fleet, error) {
	f := &tesla.Fleet{BaseURL: d.Config.FleetBaseURL, VIN: d.Config.VIN, Tokens: d.Tokens,
		Sessions: blobSessions{d.Store}}
	if withKey {
		s, err := d.LoadSecrets(ctx)
		if err != nil {
			return nil, err
		}
		k, err := tesla.ParsePrivateKeyPEM([]byte(s.PrivateKeyPEM))
		if err != nil {
			return nil, err
		}
		f.Key = k
	}
	return f, nil
}

type blobSessions struct{ s store.Store }

func (b blobSessions) Load(ctx context.Context) []byte {
	v, _ := b.s.GetBlob(ctx, store.BlobSessions)
	return v
}
func (b blobSessions) Save(ctx context.Context, v []byte) {
	_ = b.s.PutBlob(ctx, store.BlobSessions, v)
}

// LambdaDispatcher starts the worker function asynchronously.
type LambdaDispatcher struct {
	Client   *lambda.Client
	Function string
}

// WorkerEvent is the worker function's input.
type WorkerEvent struct {
	JobID string `json:"jobId,omitempty"`
	Task  string `json:"task,omitempty"` // "refresh_token" (weekly schedule)
}

// Dispatch implements api.Dispatcher.
func (l LambdaDispatcher) Dispatch(ctx context.Context, jobID string) error {
	b, _ := json.Marshal(WorkerEvent{JobID: jobID})
	_, err := l.Client.Invoke(ctx, &lambda.InvokeInput{
		FunctionName: aws.String(l.Function), InvocationType: types.InvocationTypeEvent, Payload: b,
	})
	return err
}
