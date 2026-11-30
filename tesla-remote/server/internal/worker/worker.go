// Package worker carries out one command job in the background: wake the car
// if needed, send the signed command, read the new status, and record the result.
package worker

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/url"
	"time"

	"tesla-remote/server/internal/features"
	"tesla-remote/server/internal/notify"
	"tesla-remote/server/internal/store"
	"tesla-remote/server/internal/tesla"
)

// Error codes the watch understands (it maps them to plain-language messages).
const (
	CodeAsleep     = "asleep"      // car didn't wake up in time / no signal
	CodeKeyMissing = "key_missing" // the app's key isn't on the car
	CodeTeslaAuth  = "tesla_auth"  // Tesla login expired or revoked
	CodeMaybe      = "maybe"       // may or may not have happened; check status
	CodeDisabled   = "disabled"    // feature switched off on the server
	CodeBadArgs    = "bad_args"
	CodeFailed     = "failed"
	CodeExpired    = "expired" // too late: never act on an old request
)

// Time limits, so a command can't happen long after you asked for it
// (e.g. an unlock after you've walked away). The watch waits 120 s, so the
// server always gives a final answer before the watch gives up.
const (
	StartDeadline = 30 * time.Second // job must start within this of the request
	ActDeadline   = 90 * time.Second // command must be sent within this of the request
)

// Worker runs jobs.
type Worker struct {
	Store    store.Store
	Car      tesla.Car
	Features features.Set
	Notifier notify.Notifier
	Log      *slog.Logger
	Now      func() time.Time

	WakeTimeout  time.Duration // default 75s
	PollInterval time.Duration // default 4s
}

func (w *Worker) now() time.Time {
	if w.Now != nil {
		return w.Now()
	}
	return time.Now()
}

func (w *Worker) save(ctx context.Context, j *store.Job, state, code string) {
	j.State, j.Error, j.UpdatedAt = state, code, w.now()
	if err := w.Store.PutJob(ctx, *j); err != nil {
		w.Log.Error("save job", "job", j.ID, "err", err)
	}
}

// Run carries out job id. It never returns an error for car problems; those
// are written to the job so the watch can show them.
func (w *Worker) Run(ctx context.Context, id string) error {
	j, err := w.Store.GetJob(ctx, id)
	if err != nil {
		return err
	}
	if j == nil {
		return fmt.Errorf("job %s not found", id)
	}
	if j.State != store.JobQueued {
		return nil // already handled (e.g. duplicate event)
	}
	log := w.Log.With("job", j.ID, "cmd", j.Command, "device", j.DeviceID)
	if w.now().Sub(j.CreatedAt) > StartDeadline {
		log.Warn("job too old to start", "event", "command_failed", "code", CodeExpired)
		w.save(ctx, j, store.JobFailed, CodeExpired)
		return nil
	}
	// Claim it atomically: if AWS delivers the event twice, only one runs.
	if err := w.Store.ClaimJob(ctx, j.ID, w.now()); err != nil {
		if errors.Is(err, store.ErrConflict) {
			return nil
		}
		return err
	}
	j.State = store.JobWaking

	spec, ok := features.Lookup(j.Command)
	if !ok || !w.Features.Allows(spec) {
		w.save(ctx, j, store.JobFailed, CodeDisabled)
		return nil
	}
	vals, _ := url.ParseQuery(j.Payload)
	args, err := spec.Validate(vals)
	if err != nil {
		w.save(ctx, j, store.JobFailed, CodeBadArgs)
		return nil
	}

	if err := w.ensureAwake(ctx); err != nil {
		code := codeFor(err)
		log.Warn("wake failed", "event", "command_failed", "code", code, "err", err)
		w.save(ctx, j, store.JobFailed, code)
		return nil
	}

	if w.now().Sub(j.CreatedAt) > ActDeadline {
		log.Warn("car woke too late; not sending", "event", "command_failed", "code", CodeExpired)
		w.save(ctx, j, store.JobFailed, CodeExpired)
		return nil
	}
	w.save(ctx, j, store.JobSending, "")
	err = w.Car.Execute(ctx, spec, args)
	if err != nil && spec.Repeatable && retryable(err) {
		log.Info("retrying once", "err", err)
		time.Sleep(2 * time.Second)
		err = w.Car.Execute(ctx, spec, args)
	}
	if err != nil {
		code := codeFor(err)
		log.Warn("command failed", "event", "command_failed", "code", code, "err", err)
		w.save(ctx, j, store.JobFailed, code)
		if spec.Alert && code == CodeMaybe {
			_ = w.Notifier.Notify(ctx, spec.Name+" may have run", fmt.Sprintf("%s from watch %s may have run. Check the Tesla app.", spec.Name, j.DeviceID))
		}
		return nil
	}
	log.Info("command done", "event", "command_done")
	if spec.Alert {
		msg := fmt.Sprintf("%s was sent to your car from watch %s at %s.\nIf this wasn't you, run `admin revoke-all` and remove the key in the car's Locks screen.",
			spec.Name, j.DeviceID, w.now().Format(time.RFC1123))
		if err := w.Notifier.Notify(ctx, spec.Name+" sent", msg); err != nil {
			log.Error("alert failed", "err", err)
		}
	}

	// One live read so the watch shows the real result.
	if raw, err := w.Car.LiveData(ctx); err == nil {
		if st, err := tesla.Trim(raw, true); err == nil {
			if b, err := json.Marshal(st); err == nil {
				j.Status = b
				_ = w.Store.PutBlob(ctx, store.BlobStatus, b)
			}
		}
	} else {
		log.Warn("live read after command failed", "err", err)
	}
	w.save(ctx, j, store.JobDone, "")
	return nil
}

func (w *Worker) ensureAwake(ctx context.Context) error {
	timeout, every := w.WakeTimeout, w.PollInterval
	if timeout == 0 {
		timeout = 75 * time.Second
	}
	if every == 0 {
		every = 4 * time.Second
	}
	state, err := w.Car.State(ctx)
	if err != nil {
		return err
	}
	if state == "online" {
		return nil
	}
	if err := w.Car.Wake(ctx); err != nil {
		return err
	}
	deadline := w.now().Add(timeout)
	for w.now().Before(deadline) {
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(every):
		}
		state, err = w.Car.State(ctx)
		if err == nil && state == "online" {
			return nil
		}
	}
	return tesla.ErrAsleep
}

func retryable(err error) bool {
	return !errors.Is(err, tesla.ErrKeyMissing) && !errors.Is(err, tesla.ErrAuth) &&
		!errors.Is(err, tesla.ErrNotLoggedIn) && !errors.Is(err, tesla.ErrMaybe)
}

func codeFor(err error) string {
	switch {
	case errors.Is(err, tesla.ErrAsleep), errors.Is(err, context.DeadlineExceeded):
		return CodeAsleep
	case errors.Is(err, tesla.ErrKeyMissing):
		return CodeKeyMissing
	case errors.Is(err, tesla.ErrAuth), errors.Is(err, tesla.ErrNotLoggedIn):
		return CodeTeslaAuth
	case errors.Is(err, tesla.ErrMaybe):
		return CodeMaybe
	}
	return CodeFailed
}
