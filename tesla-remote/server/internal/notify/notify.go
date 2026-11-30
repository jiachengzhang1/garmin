// Package notify sends you an alert (email or phone push via AWS SNS) when
// something important happens, like the car being unlocked.
package notify

import (
	"context"
	"fmt"
	"log/slog"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/service/sns"
)

// Notifier sends a short alert.
type Notifier interface {
	Notify(ctx context.Context, subject, message string) error
}

// SNS publishes to an SNS topic (subscribe your email/phone to it).
type SNS struct {
	Client   *sns.Client
	TopicARN string
}

// Notify implements Notifier.
func (s SNS) Notify(ctx context.Context, subject, message string) error {
	_, err := s.Client.Publish(ctx, &sns.PublishInput{
		TopicArn: aws.String(s.TopicARN),
		Subject:  aws.String(truncate("Tesla watch: "+subject, 99)),
		Message:  aws.String(message),
	})
	if err != nil {
		return fmt.Errorf("sns publish: %w", err)
	}
	return nil
}

// Log just logs (local development).
type Log struct{ Logger *slog.Logger }

// Notify implements Notifier.
func (l Log) Notify(_ context.Context, subject, message string) error {
	l.Logger.Info("ALERT", "event", "alert", "subject", subject, "message", message)
	return nil
}

func truncate(s string, n int) string {
	if len(s) <= n {
		return s
	}
	return s[:n]
}
