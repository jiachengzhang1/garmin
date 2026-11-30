// Command worker runs in AWS Lambda. It carries out command jobs started by the
// API, and once a week refreshes the Tesla login so it never expires.
package main

import (
	"context"
	"errors"
	"log/slog"
	"os"

	"github.com/aws/aws-lambda-go/lambda"

	"tesla-remote/server/internal/app"
	"tesla-remote/server/internal/worker"
)

func main() {
	ctx := context.Background()
	d, err := app.Build(ctx)
	if err != nil {
		slog.Error("startup", "err", err)
		os.Exit(1)
	}
	car, err := d.Fleet(ctx, true)
	if err != nil {
		slog.Error("startup", "err", err)
		os.Exit(1)
	}
	w := &worker.Worker{Store: d.Store, Car: car, Features: d.Config.Features, Notifier: d.Notifier, Log: d.Log}

	lambda.Start(func(ctx context.Context, ev app.WorkerEvent) error {
		switch {
		case ev.Task == "refresh_token":
			if err := d.Tokens.ForceRefresh(ctx); err != nil {
				d.Log.Error("weekly token refresh failed", "event", "token_refresh_failed", "err", err)
				_ = d.Notifier.Notify(ctx, "Tesla login needs attention",
					"The weekly Tesla login refresh failed. Run `admin login` again. Error: "+err.Error())
				return err
			}
			d.Log.Info("token refreshed", "event", "token_refreshed")
			return nil
		case ev.JobID != "":
			return w.Run(ctx, ev.JobID)
		}
		return errors.New("unknown event")
	})
}
