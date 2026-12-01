package main

import (
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

const fakeWhoami = "Hostname: whoami-7d9f-abcde\nIP: 127.0.0.1\nIP: 10.244.1.23\nRemoteAddr: 10.244.2.5:51234\nGET / HTTP/1.1\n"

func testServer(t *testing.T, whoamiURL string) *server {
	t.Helper()
	cfg := config{
		Port:      "0",
		WhoamiURL: whoamiURL,
		Version:   "test",
		PodName:   "web-abc",
		PodIP:     "10.244.2.5",
		NodeName:  "worker-1",
	}
	return newServer(cfg, slog.New(slog.NewTextHandler(io.Discard, nil)))
}

func fakeBackend(t *testing.T, status int, hits *atomic.Int32) *httptest.Server {
	t.Helper()
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		if hits != nil {
			hits.Add(1)
		}
		w.WriteHeader(status)
		_, _ = io.WriteString(w, fakeWhoami)
	}))
	t.Cleanup(ts.Close)
	return ts
}

func do(t *testing.T, h http.Handler, path string) *httptest.ResponseRecorder {
	t.Helper()
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
	return rec
}

func TestHealthzAlwaysOK(t *testing.T) {
	// Backend inexistente: liveness não depende dele.
	s := testServer(t, "http://127.0.0.1:1")
	rec := do(t, s.routes(), "/healthz")
	if rec.Code != http.StatusOK {
		t.Fatalf("healthz: esperado 200, obtido %d", rec.Code)
	}
}

func TestReadyzBackendUp(t *testing.T) {
	be := fakeBackend(t, http.StatusOK, nil)
	s := testServer(t, be.URL)
	if rec := do(t, s.routes(), "/readyz"); rec.Code != http.StatusOK {
		t.Fatalf("readyz: esperado 200, obtido %d (%s)", rec.Code, rec.Body.String())
	}
}

func TestReadyzBackendDown(t *testing.T) {
	be := fakeBackend(t, http.StatusOK, nil)
	url := be.URL
	be.Close()
	s := testServer(t, url)
	if rec := do(t, s.routes(), "/readyz"); rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("readyz: esperado 503, obtido %d", rec.Code)
	}
}

func TestReadyzBackend5xx(t *testing.T) {
	be := fakeBackend(t, http.StatusInternalServerError, nil)
	s := testServer(t, be.URL)
	if rec := do(t, s.routes(), "/readyz"); rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("readyz: esperado 503, obtido %d", rec.Code)
	}
}

func TestReadyzIsCached(t *testing.T) {
	var hits atomic.Int32
	be := fakeBackend(t, http.StatusOK, &hits)
	s := testServer(t, be.URL)
	h := s.routes()
	for range 5 {
		do(t, h, "/readyz")
	}
	if n := hits.Load(); n != 1 {
		t.Fatalf("esperado 1 chamada ao backend dentro do TTL, obtidas %d", n)
	}
	s.ready.mu.Lock()
	s.ready.checked = time.Now().Add(-readyCacheTTL - time.Millisecond)
	s.ready.mu.Unlock()
	do(t, h, "/readyz")
	if n := hits.Load(); n != 2 {
		t.Fatalf("esperado nova chamada após o TTL, total %d", n)
	}
}

func TestReadyzShuttingDown(t *testing.T) {
	be := fakeBackend(t, http.StatusOK, nil)
	s := testServer(t, be.URL)
	s.shuttingDown.Store(true)
	if rec := do(t, s.routes(), "/readyz"); rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("readyz em shutdown: esperado 503, obtido %d", rec.Code)
	}
}

func TestAPIWhoami(t *testing.T) {
	be := fakeBackend(t, http.StatusOK, nil)
	s := testServer(t, be.URL)
	req := httptest.NewRequest(http.MethodGet, "/api/whoami", nil)
	req.Header.Set("X-Forwarded-For", "203.0.113.7")
	req.Header.Set("X-Forwarded-Proto", "https")
	rec := httptest.NewRecorder()
	s.routes().ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("esperado 200, obtido %d", rec.Code)
	}
	body := strings.TrimSpace(rec.Body.String())
	if strings.Contains(body, "\n") {
		t.Fatalf("JSON deveria ocupar uma linha: %q", body)
	}
	var d pageData
	if err := json.Unmarshal([]byte(body), &d); err != nil {
		t.Fatal(err)
	}
	if d.Backend.Pod != "whoami-7d9f-abcde" || d.Backend.IP != "10.244.1.23" {
		t.Errorf("backend parseado errado: %+v", d.Backend)
	}
	if d.App.Pod != "web-abc" || d.App.Node != "worker-1" {
		t.Errorf("app errado: %+v", d.App)
	}
	if d.Client.ForwardedFor != "203.0.113.7" || d.Client.ForwardedProto != "https" {
		t.Errorf("cabeçalhos errados: %+v", d.Client)
	}
	if d.DemoMessage != notConfigured {
		t.Errorf("demo_message: esperado %q, obtido %q", notConfigured, d.DemoMessage)
	}
}

func TestIndexSecurityHeaders(t *testing.T) {
	be := fakeBackend(t, http.StatusOK, nil)
	s := testServer(t, be.URL)
	rec := do(t, s.routes(), "/")
	if rec.Code != http.StatusOK {
		t.Fatalf("esperado 200, obtido %d", rec.Code)
	}
	if got := rec.Header().Get("Content-Security-Policy"); got != contentSecurityPolicy {
		t.Errorf("CSP ausente ou diferente: %q", got)
	}
	if rec.Header().Get("X-Content-Type-Options") != "nosniff" {
		t.Error("X-Content-Type-Options ausente")
	}
	if !strings.Contains(rec.Body.String(), "whoami-7d9f-abcde") {
		t.Error("página não mostra o pod do backend")
	}
}

func TestMetricsExposed(t *testing.T) {
	be := fakeBackend(t, http.StatusOK, nil)
	s := testServer(t, be.URL)
	h := s.routes()
	do(t, h, "/api/whoami")
	body := do(t, h, "/metrics").Body.String()
	for _, want := range []string{
		"web_http_requests_total",
		"web_http_request_duration_seconds",
		"web_whoami_request_duration_seconds",
		`web_build_info{version="test"} 1`,
	} {
		if !strings.Contains(body, want) {
			t.Errorf("métrica ausente: %s", want)
		}
	}
}

func TestUnknownPath404(t *testing.T) {
	s := testServer(t, "http://127.0.0.1:1")
	if rec := do(t, s.routes(), "/nao-existe"); rec.Code != http.StatusNotFound {
		t.Fatalf("esperado 404, obtido %d", rec.Code)
	}
}
