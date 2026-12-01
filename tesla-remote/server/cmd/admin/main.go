// Command admin is the laptop tool for setting up and managing the server.
//
// It uses your own AWS login (aws configure / SSO) and the same environment
// variables as the Lambda functions. Get them from Terraform:
//
//	eval "$(terraform -chdir=../infra output -raw admin_env)"
//
// Run `admin help` for the list of commands.
package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"strings"
	"time"

	"golang.org/x/term"

	"tesla-remote/server/internal/app"
	"tesla-remote/server/internal/auth"
	"tesla-remote/server/internal/features"
	"tesla-remote/server/internal/store"
	"tesla-remote/server/internal/tesla"
	"tesla-remote/server/internal/worker"
)

const usage = `admin — manage your Tesla watch server

Setup (run once, in this order):
  keygen                     make the car key pair (private-key.pem, public-key.pem)
  put-secrets                store the Tesla client secret + private key in AWS (encrypted)
  register                   tell Tesla about your domain (needs public key live on the domain)
  check-keypage              check the key page serves exactly your car key's public half
                             (run it right before approving the key in the Tesla app)
  login                      sign in to Tesla in your browser; stores the login (encrypted)

Everyday:
  pair                       get a 6-digit code to pair your watch (valid 10 minutes)
  devices                    list paired watches
  revoke <device-id>         cut off one watch immediately
  revoke-all                 cut off every watch immediately
  status                     show the last known car status
  test-command <cmd> [k=v]   send a command from the laptop, e.g. test-command lock
  refresh-token              refresh the Tesla login now
`

func main() {
	if len(os.Args) < 2 || os.Args[1] == "help" || os.Args[1] == "-h" {
		fmt.Print(usage)
		return
	}
	if err := mainErr(os.Args[1], os.Args[2:]); err != nil {
		fmt.Fprintln(os.Stderr, "error:", err)
		os.Exit(1)
	}
}

func mainErr(cmd string, args []string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	if cmd == "keygen" {
		return keygen()
	}
	d, err := app.Build(ctx)
	if err != nil {
		return err
	}
	return run(ctx, d, cmd, args)
}

func run(ctx context.Context, d *app.Deps, cmd string, args []string) error {
	switch cmd {
	case "put-secrets":
		return putSecrets(ctx, d, args)
	case "check-keypage":
		url, err := checkKeyPage(ctx, d)
		if err != nil {
			return err
		}
		fmt.Println("OK:", url, "serves exactly the public half of the car key stored in AWS.")
		return nil
	case "register":
		return register(ctx, d)
	case "login":
		return login(ctx, d)
	case "pair":
		return pair(ctx, d)
	case "devices":
		return devices(ctx, d)
	case "revoke":
		if len(args) != 1 {
			return errors.New("usage: admin revoke <device-id>")
		}
		if err := d.Store.DeleteDevice(ctx, args[0]); err != nil {
			if errors.Is(err, store.ErrNotFound) {
				fmt.Println("No watch with id", args[0], "- NOTHING was revoked. Paired watches:")
				_ = devices(ctx, d)
				return errors.New("check the id and try again (or use revoke-all)")
			}
			return err
		}
		fmt.Println("Revoked", args[0], "- that watch can no longer send anything. Still paired:")
		return devices(ctx, d)
	case "revoke-all":
		return revokeAll(ctx, d)
	case "status":
		b, err := d.Store.GetBlob(ctx, store.BlobStatus)
		if err != nil {
			return err
		}
		fmt.Println(string(b))
		return nil
	case "test-command":
		return testCommand(ctx, d, args)
	case "refresh-token":
		if err := d.Tokens.ForceRefresh(ctx); err != nil {
			return err
		}
		fmt.Println("Tesla login refreshed.")
		return nil
	}
	return fmt.Errorf("unknown command %q (try: admin help)", cmd)
}

func keygen() error {
	for _, f := range []string{"private-key.pem", "public-key.pem"} {
		if _, err := os.Stat(f); err == nil {
			return fmt.Errorf("%s already exists; refusing to overwrite", f)
		}
	}
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return err
	}
	der, err := x509.MarshalECPrivateKey(k)
	if err != nil {
		return err
	}
	if err := os.WriteFile("private-key.pem", pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: der}), 0o600); err != nil {
		return err
	}
	pub, err := x509.MarshalPKIXPublicKey(&k.PublicKey)
	if err != nil {
		return err
	}
	if err := os.WriteFile("public-key.pem", pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: pub}), 0o644); err != nil { //nolint:gosec // public key is meant to be public
		return err
	}
	fmt.Println(`Created private-key.pem (SECRET) and public-key.pem (public).
Next:
  1. admin put-secrets -key private-key.pem
  2. Copy public-key.pem into infra/public-key.pem and run terraform apply (publishes it on your domain).
  3. Save private-key.pem in your password manager, then delete it from this folder.`)
	return nil
}

func putSecrets(ctx context.Context, d *app.Deps, args []string) error {
	fs := flag.NewFlagSet("put-secrets", flag.ExitOnError)
	keyFile := fs.String("key", "private-key.pem", "private key file from `admin keygen`")
	_ = fs.Parse(args)
	pemText, err := os.ReadFile(*keyFile)
	if err != nil {
		return err
	}
	if _, err := tesla.ParsePrivateKeyPEM(pemText); err != nil {
		return err
	}
	fmt.Print("Paste the Tesla app's Client Secret (input hidden): ")
	secret, err := term.ReadPassword(int(os.Stdin.Fd()))
	fmt.Println()
	if err != nil {
		return err
	}
	s := strings.TrimSpace(string(secret))
	if s == "" {
		return errors.New("empty client secret")
	}
	if err := d.PutSecrets(ctx, app.Secrets{ClientSecret: s, PrivateKeyPEM: string(pemText)}); err != nil {
		return err
	}
	fmt.Println("Stored in AWS Secrets Manager (encrypted). Now back up", *keyFile, "in your password manager and delete it here.")
	return nil
}

// sameKey checks that a served public key PEM is the public half of privPEM.
func sameKey(servedPEM, privPEM []byte) error {
	pub, err := tesla.PublicKeyBytes(servedPEM)
	if err != nil {
		return err
	}
	priv, err := tesla.ParsePrivateKeyPEM(privPEM)
	if err != nil {
		return fmt.Errorf("stored car key: %w", err)
	}
	if !bytes.Equal(pub, priv.PublicBytes()) {
		return errors.New("serves a DIFFERENT public key than the car key stored in AWS; re-upload infra/public-key.pem")
	}
	return nil
}

// checkKeyPage fetches the key page and checks it serves exactly the public
// half of the car key stored in AWS (the page lives outside AWS).
func checkKeyPage(ctx context.Context, d *app.Deps) (string, error) {
	if d.Config.Domain == "" {
		return "", errors.New("TESLA_KEY_DOMAIN / APP_DOMAIN not set")
	}
	keyURL := "https://" + d.Config.Domain + "/.well-known/appspecific/com.tesla.3p.public-key.pem"
	res, err := http.Get(keyURL) //nolint:gosec,noctx // fixed URL built from our own config
	if err != nil {
		return keyURL, fmt.Errorf("public key not reachable at %s: %w", keyURL, err)
	}
	served, _ := io.ReadAll(io.LimitReader(res.Body, 4096))
	_ = res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return keyURL, fmt.Errorf("public key not live at %s (HTTP %d); publish the key page first (docs/SETUP.md step 2b)", keyURL, res.StatusCode)
	}
	s, err := d.LoadSecrets(ctx)
	if err != nil {
		return keyURL, err
	}
	if err := sameKey(served, []byte(s.PrivateKeyPEM)); err != nil {
		return keyURL, fmt.Errorf("key page %s: %w", keyURL, err)
	}
	return keyURL, nil
}

func register(ctx context.Context, d *app.Deps) error {
	if _, err := checkKeyPage(ctx, d); err != nil {
		return err
	}
	s, err := d.LoadSecrets(ctx)
	if err != nil {
		return err
	}
	oc := &tesla.OAuthClient{ClientID: d.Config.ClientID, ClientSecret: s.ClientSecret, Audience: d.Config.FleetBaseURL}
	tok, err := oc.PartnerToken(ctx)
	if err != nil {
		return err
	}
	body, _ := json.Marshal(map[string]string{"domain": d.Config.Domain})
	req, _ := http.NewRequestWithContext(ctx, http.MethodPost, d.Config.FleetBaseURL+"/api/1/partner_accounts", bytes.NewReader(body))
	req.Header.Set("Authorization", "Bearer "+tok)
	req.Header.Set("Content-Type", "application/json")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return err
	}
	defer func() { _ = resp.Body.Close() }()
	out, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("register failed: HTTP %d %s", resp.StatusCode, out)
	}
	fmt.Printf("Registered %s with Tesla.\nNext: run `admin check-keypage`, then on your phone open https://tesla.com/_ak/%s and approve the key in the Tesla app (be near the car).\n", d.Config.Domain, d.Config.Domain)
	return nil
}

const redirectURI = "http://localhost:8765/callback"

func login(ctx context.Context, d *app.Deps) error {
	s, err := d.LoadSecrets(ctx)
	if err != nil {
		return err
	}
	sb := make([]byte, 16)
	_, _ = rand.Read(sb)
	state := hex.EncodeToString(sb)
	q := url.Values{"response_type": {"code"}, "client_id": {d.Config.ClientID}, "redirect_uri": {redirectURI},
		"scope": {tesla.Scopes}, "state": {state}, "prompt_missing_scopes": {"true"}}
	authURL := tesla.AuthorizeURL + "?" + q.Encode()

	ln, err := (&net.ListenConfig{}).Listen(ctx, "tcp", "127.0.0.1:8765")
	if err != nil {
		return fmt.Errorf("port 8765 busy: %w", err)
	}
	codeCh := make(chan string, 1)
	errCh := make(chan error, 1)
	srv := &http.Server{ReadHeaderTimeout: 5 * time.Second, Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/callback" {
			http.NotFound(w, r)
			return
		}
		if r.URL.Query().Get("state") != state {
			// Ignore it (another web page may poke localhost); keep waiting for Tesla.
			http.Error(w, "state mismatch", http.StatusBadRequest)
			return
		}
		if e := r.URL.Query().Get("error"); e != "" {
			http.Error(w, e, http.StatusBadRequest)
			errCh <- fmt.Errorf("tesla said: %s", e)
			return
		}
		_, _ = io.WriteString(w, "Signed in. You can close this tab and go back to the terminal.")
		codeCh <- r.URL.Query().Get("code")
	})}
	go func() { _ = srv.Serve(ln) }()
	defer func() { _ = srv.Close() }()

	fmt.Println("Opening your browser to sign in to Tesla. If it doesn't open, visit:\n ", authURL)
	_ = exec.CommandContext(ctx, "open", authURL).Start() //nolint:gosec // fixed binary, URL built from config

	var code string
	select {
	case code = <-codeCh:
	case err := <-errCh:
		return err
	case <-ctx.Done():
		return errors.New("timed out waiting for sign-in")
	}
	oc := &tesla.OAuthClient{ClientID: d.Config.ClientID, ClientSecret: s.ClientSecret, Audience: d.Config.FleetBaseURL}
	t, err := oc.ExchangeCode(ctx, code, redirectURI)
	if err != nil {
		return err
	}
	ver := 0
	if cur, err := d.Store.GetTokens(ctx); err == nil && cur != nil {
		ver = cur.Version
	}
	if err := d.Tokens.Save(ctx, t, ver); err != nil {
		return err
	}
	fmt.Println("Tesla login stored (encrypted). Try: admin test-command refresh")
	return nil
}

func pair(ctx context.Context, d *app.Deps) error {
	code, hash, err := auth.NewPairCode()
	if err != nil {
		return err
	}
	if err := d.Store.PutPairing(ctx, store.Pairing{CodeHash: hash, ExpiresAt: time.Now().Add(auth.PairCodeTTL)}); err != nil {
		return err
	}
	fmt.Printf(`
  Pairing code:  %s   (works once, for 10 minutes, 5 tries)

  On your phone: Garmin Connect → your watch → Connect IQ apps → Tesla Remote → Settings
  → "Pairing code" → enter the code → Save. Then open the app on the watch.
`, code)
	return nil
}

func devices(ctx context.Context, d *app.Deps) error {
	ds, err := d.Store.ListDevices(ctx)
	if err != nil {
		return err
	}
	if len(ds) == 0 {
		fmt.Println("No paired watches.")
	}
	for _, dv := range ds {
		fmt.Printf("%s  %-12s  paired %s\n", dv.ID, dv.Name, dv.CreatedAt.Format("2006-01-02 15:04"))
	}
	return nil
}

func revokeAll(ctx context.Context, d *app.Deps) error {
	fmt.Print("Cut off EVERY paired watch now? Type yes: ")
	line, _ := bufio.NewReader(os.Stdin).ReadString('\n')
	if strings.TrimSpace(line) != "yes" {
		return errors.New("cancelled")
	}
	ds, err := d.Store.ListDevices(ctx)
	if err != nil {
		return err
	}
	for _, dv := range ds {
		if err := d.Store.DeleteDevice(ctx, dv.ID); err != nil {
			return err
		}
		fmt.Println("Revoked", dv.ID)
	}
	fmt.Println("Done. If you suspect a break-in, also remove the key from the car (Controls → Locks) and see SECURITY.md.")
	return nil
}

func testCommand(ctx context.Context, d *app.Deps, args []string) error {
	if len(args) < 1 {
		return fmt.Errorf("usage: admin test-command <cmd> [k=v ...]\ncommands: %s", strings.Join(features.Names(), ", "))
	}
	vals := url.Values{"cmd": {args[0]}}
	for _, kv := range args[1:] {
		k, v, ok := strings.Cut(kv, "=")
		if !ok {
			return fmt.Errorf("bad argument %q, want key=value", kv)
		}
		vals.Set(k, v)
	}
	car, err := d.Fleet(ctx, true)
	if err != nil {
		return err
	}
	w := &worker.Worker{Store: d.Store, Car: car, Features: d.Config.Features, Notifier: d.Notifier, Log: d.Log}
	idb := make([]byte, 16)
	_, _ = rand.Read(idb)
	j := store.Job{ID: hex.EncodeToString(idb), DeviceID: "admin-laptop", Command: args[0], Payload: vals.Encode(),
		State: store.JobQueued, CreatedAt: time.Now(), UpdatedAt: time.Now()}
	if err := d.Store.PutJob(ctx, j); err != nil {
		return err
	}
	fmt.Println("Sending", args[0], "(waking the car can take up to a minute)…")
	if err := w.Run(ctx, j.ID); err != nil {
		return err
	}
	res, err := d.Store.GetJob(ctx, j.ID)
	if err != nil {
		return err
	}
	fmt.Printf("Result: %s %s\n%s\n", res.State, res.Error, res.Status)
	return nil
}
