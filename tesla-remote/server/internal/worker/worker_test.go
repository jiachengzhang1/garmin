package worker

import (
	"context"
	"io"
	"log/slog"
	"sync"
	"testing"
	"time"

	"tesla-remote/server/internal/features"
	"tesla-remote/server/internal/notify"
	"tesla-remote/server/internal/store"
	"tesla-remote/server/internal/tesla"
)

func setup(t *testing.T, now time.Time) (*Worker, *store.Memory, *tesla.Fake) {
	t.Helper()
	st := store.NewMemory()
	st.Now = func() time.Time { return now }
	car := tesla.NewFake()
	car.WakeDelay = 0
	fs, _ := features.Parse("lock,unlock")
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	w := &Worker{Store: st, Car: car, Features: fs, Notifier: notify.Log{Logger: log}, Log: log,
		Now: func() time.Time { return now }, WakeTimeout: time.Second, PollInterval: time.Millisecond}
	return w, st, car
}

func TestOldJobIsNeverRun(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	w, st, car := setup(t, now)
	ctx := context.Background()
	_ = st.PutJob(ctx, store.Job{ID: "j1", Command: "unlock", Payload: "cmd=unlock", State: store.JobQueued, CreatedAt: now.Add(-StartDeadline - time.Second)})
	if err := w.Run(ctx, "j1"); err != nil {
		t.Fatal(err)
	}
	j, _ := st.GetJob(ctx, "j1")
	if j.State != store.JobFailed || j.Error != CodeExpired || len(car.Executed) != 0 {
		t.Fatalf("old unlock must not run: %+v executed=%v", j, car.Executed)
	}
}

func TestDuplicateEventRunsOnce(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	w, st, car := setup(t, now)
	ctx := context.Background()
	_ = st.PutJob(ctx, store.Job{ID: "j2", Command: "lock", Payload: "cmd=lock", State: store.JobQueued, CreatedAt: now})
	var wg sync.WaitGroup
	for i := 0; i < 3; i++ {
		wg.Add(1)
		go func() { defer wg.Done(); _ = w.Run(ctx, "j2") }()
	}
	wg.Wait()
	if len(car.Executed) != 1 {
		t.Fatalf("expected exactly one execution, got %v", car.Executed)
	}
}

func TestAsleepCarReportsAsleep(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	w, st, car := setup(t, now)
	car.WakeDelay = time.Hour // never wakes
	ctx := context.Background()
	w.Now = time.Now
	_ = st.PutJob(ctx, store.Job{ID: "j3", Command: "lock", Payload: "cmd=lock", State: store.JobQueued, CreatedAt: time.Now()})
	st.Now = time.Now
	_ = w.Run(ctx, "j3")
	j, _ := st.GetJob(ctx, "j3")
	if j.State != store.JobFailed || j.Error != CodeAsleep {
		t.Fatalf("got %+v", j)
	}
}
