// Command api is the HTTPS API the watch calls.
//
// In AWS it runs as a Lambda behind API Gateway. With -local it runs a local
// server with a pretend car, so you can try the watch app in Garmin's simulator
// without AWS or a real Tesla:
//
//	go run ./cmd/api -local
package main

import (
	"context"
	"crypto/rand"
	"flag"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/aws/aws-lambda-go/lambda"
	awslambda "github.com/aws/aws-sdk-go-v2/service/lambda"

	"tesla-remote/server/internal/api"
	"tesla-remote/server/internal/app"
	"tesla-remote/server/internal/auth"
	"tesla-remote/server/internal/features"
	"tesla-remote/server/internal/lambdahttp"
	"tesla-remote/server/internal/notify"
	"tesla-remote/server/internal/seal"
	"tesla-remote/server/internal/store"
	"tesla-remote/server/internal/tesla"
	"tesla-remote/server/internal/worker"
)

func main() {
	local := flag.Bool("local", false, "run a local server with a pretend car (for the watch simulator)")
	addr := flag.String("addr", "127.0.0.1:8080", "listen address for -local")
	feat := flag.String("features", "lock,unlock,climate,charging,sentry", "features for -local")
	pairCode := flag.String("pair-code", "", "fixed 6-digit pairing code for -local (default: random)")
	fail := flag.String("fail", "", "comma-separated commands the pretend car refuses, e.g. sentry_on (for testing error screens)")
	flag.Parse()
	if *local {
		runLocal(*addr, *feat, *pairCode, *fail)
		return
	}
	ctx := context.Background()
	d, err := app.Build(ctx)
	if err != nil {
		slog.Error("startup", "err", err)
		os.Exit(1)
	}
	car, err := d.Fleet(ctx, false) // API never signs commands: no private key here
	if err != nil {
		slog.Error("startup", "err", err)
		os.Exit(1)
	}
	srv := &api.Server{Store: d.Store, Sealer: d.Sealer, Car: car, Features: d.Config.Features,
		Dispatcher: app.LambdaDispatcher{Client: awslambda.NewFromConfig(d.AWS), Function: d.Config.WorkerFunc},
		Notifier:   d.Notifier, Log: d.Log, PublicKeyPEM: d.Config.PublicKeyPEM, VIN: d.Config.VIN}
	lambda.Start(lambdahttp.Handler(srv))
}

type goDispatch struct{ w *worker.Worker }

func (g goDispatch) Dispatch(_ context.Context, id string) error {
	// The job must outlive the HTTP request, like the async Lambda in AWS.
	go func() { _ = g.w.Run(context.Background(), id) }() //nolint:gosec // intentional detached context
	return nil
}

func runLocal(addr, feat, fixedCode, fail string) {
	log := slog.New(slog.NewTextHandler(os.Stdout, nil))
	fs, err := features.Parse(feat)
	if err != nil {
		log.Error("features", "err", err)
		os.Exit(1)
	}
	key := make([]byte, 32)
	_, _ = rand.Read(key)
	sl, _ := seal.NewLocal(key)
	st := store.NewMemory()
	car := tesla.NewFake()
	car.FailAlways = map[string]bool{}
	for _, c := range strings.Split(fail, ",") {
		if c = strings.TrimSpace(c); c != "" {
			car.FailAlways[c] = true
		}
	}
	n := notify.Log{Logger: log}
	w := &worker.Worker{Store: st, Car: car, Features: fs, Notifier: n, Log: log}
	srv := &api.Server{Store: st, Sealer: sl, Car: car, Features: fs, Dispatcher: goDispatch{w}, Notifier: n, Log: log,
		VIN: "5YJ30123456789ABC"} // made-up VIN for the pretend car

	code, hash, _ := auth.NewPairCode()
	if fixedCode != "" {
		if !auth.ValidPairCodeFormat(fixedCode) {
			log.Error("pair-code must be 6 digits")
			os.Exit(2)
		}
		code, hash = fixedCode, auth.HashPairCode(fixedCode)
	}
	// Local test server: allow re-pairing the simulator any number of times.
	go func() {
		for range time.Tick(5 * time.Second) {
			if p, _ := st.GetPairing(context.Background()); p == nil {
				_ = st.PutPairing(context.Background(), store.Pairing{CodeHash: hash, ExpiresAt: time.Now().Add(time.Hour)})
			}
		}
	}()
	_ = st.PutPairing(context.Background(), store.Pairing{CodeHash: hash, ExpiresAt: time.Now().Add(time.Hour)})
	fmt.Printf("\n  Local test server with a PRETEND car on http://%s\n  Pairing code (valid 1 hour): %s\n  Features: %v\n  Always fails: %q\n\n", addr, code, fs.List(), fail)

	hs := &http.Server{Addr: addr, Handler: srv, ReadHeaderTimeout: 5 * time.Second}
	if err := hs.ListenAndServe(); err != nil {
		log.Error("listen", "err", err)
	}
}
