// Package lambdahttp runs a normal http.Handler behind API Gateway (HTTP API,
// payload v2). Keeping the app a plain http.Handler means the same code runs
// locally for the watch simulator and in AWS.
package lambdahttp

import (
	"bytes"
	"context"
	"encoding/base64"
	"net/http"
	"strings"

	"github.com/aws/aws-lambda-go/events"
)

// MaxBody is the largest request body accepted (the app limits further).
const MaxBody = 8 << 10

type writer struct {
	header http.Header
	code   int
	body   bytes.Buffer
}

func (w *writer) Header() http.Header { return w.header }
func (w *writer) Write(b []byte) (int, error) {
	if w.code == 0 {
		w.code = http.StatusOK
	}
	return w.body.Write(b)
}
func (w *writer) WriteHeader(code int) {
	if w.code == 0 {
		w.code = code
	}
}

// Handler adapts h to a Lambda handler function.
func Handler(h http.Handler) func(context.Context, events.APIGatewayV2HTTPRequest) (events.APIGatewayV2HTTPResponse, error) {
	return func(ctx context.Context, e events.APIGatewayV2HTTPRequest) (events.APIGatewayV2HTTPResponse, error) {
		body := []byte(e.Body)
		if e.IsBase64Encoded {
			dec, err := base64.StdEncoding.DecodeString(e.Body)
			if err != nil {
				return events.APIGatewayV2HTTPResponse{StatusCode: http.StatusBadRequest}, nil
			}
			body = dec
		}
		if len(body) > MaxBody {
			return events.APIGatewayV2HTTPResponse{StatusCode: http.StatusRequestEntityTooLarge}, nil
		}
		url := e.RawPath
		if e.RawQueryString != "" {
			url += "?" + e.RawQueryString
		}
		req, err := http.NewRequestWithContext(ctx, e.RequestContext.HTTP.Method, url, bytes.NewReader(body))
		if err != nil {
			return events.APIGatewayV2HTTPResponse{StatusCode: http.StatusBadRequest}, nil
		}
		for k, v := range e.Headers {
			req.Header.Set(k, v)
		}
		// Use API Gateway's view of the caller, not a client-supplied header.
		req.Header.Set("X-Forwarded-For", e.RequestContext.HTTP.SourceIP)
		req.RemoteAddr = e.RequestContext.HTTP.SourceIP
		req.Header.Set("X-Request-Id", e.RequestContext.RequestID)

		w := &writer{header: http.Header{}}
		h.ServeHTTP(w, req)
		if w.code == 0 {
			w.code = http.StatusOK
		}
		headers := map[string]string{}
		for k, v := range w.header {
			headers[k] = strings.Join(v, ",")
		}
		return events.APIGatewayV2HTTPResponse{StatusCode: w.code, Headers: headers, Body: w.body.String()}, nil
	}
}
