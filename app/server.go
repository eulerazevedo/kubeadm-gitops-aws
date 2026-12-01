package main

import (
	"bufio"
	"context"
	"embed"
	"encoding/json"
	"fmt"
	"html/template"
	"io"
	"io/fs"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

//go:embed web/index.html web/static
var webFS embed.FS

// Política de segurança de conteúdo: só recursos próprios, mais o CSS do
// Fontshare (api.fontshare.com) e os arquivos de fonte (cdn.fontshare.com).
// HSTS não é definido aqui: fica a cargo do Ingress (nginx.org/hsts).
const contentSecurityPolicy = "default-src 'none'; " +
	"script-src 'self'; " +
	"style-src 'self' https://api.fontshare.com; " +
	"font-src https://cdn.fontshare.com; " +
	"img-src 'self' data:; " +
	"connect-src 'self'; " +
	"base-uri 'none'; form-action 'none'; frame-ancestors 'none'"

const (
	maxBackendBody = 64 << 10
	readyCacheTTL  = 2 * time.Second
)

type server struct {
	cfg          config
	log          *slog.Logger
	client       *http.Client
	metrics      *metrics
	tmpl         *template.Template
	ready        *readinessCache
	shuttingDown atomic.Bool
}

func newServer(cfg config, logger *slog.Logger) *server {
	s := &server{
		cfg: cfg,
		log: logger,
		client: &http.Client{
			Timeout: 3 * time.Second,
			Transport: &http.Transport{
				MaxIdleConns:          50,
				MaxIdleConnsPerHost:   50,
				IdleConnTimeout:       30 * time.Second,
				ResponseHeaderTimeout: 2 * time.Second,
				// Conexões novas a cada requisição deixam o balanceamento entre
				// pods do whoami visível na demo (keep-alive prenderia um pod só).
				DisableKeepAlives: true,
			},
		},
		metrics: newMetrics(cfg.Version),
		tmpl:    template.Must(template.ParseFS(webFS, "web/index.html")),
	}
	s.ready = &readinessCache{ttl: readyCacheTTL, check: s.checkBackend}
	return s
}

func (s *server) routes() http.Handler {
	static, _ := fs.Sub(webFS, "web/static")
	mux := http.NewServeMux()
	handle := func(pattern, route string, h http.Handler) {
		mux.Handle(pattern, s.metrics.instrument(route, h))
	}
	handle("GET /{$}", "/", http.HandlerFunc(s.handleIndex))
	handle("GET /api/whoami", "/api/whoami", http.HandlerFunc(s.handleAPI))
	handle("GET /healthz", "/healthz", http.HandlerFunc(s.handleHealthz))
	handle("GET /readyz", "/readyz", http.HandlerFunc(s.handleReadyz))
	handle("GET /metrics", "/metrics", s.metrics.handler())
	handle("GET /static/", "/static", http.StripPrefix("/static/", http.FileServerFS(static)))
	return s.securityHeaders(s.accessLog(mux))
}

// ---------- modelo de resposta ----------

type pageData struct {
	App         appInfo     `json:"app"`
	Backend     backendInfo `json:"backend"`
	Client      clientInfo  `json:"client"`
	DemoMessage string      `json:"demo_message"`
	Raw         string      `json:"-"`
}

type appInfo struct {
	Pod     string `json:"pod"`
	IP      string `json:"ip"`
	Node    string `json:"node"`
	Version string `json:"version"`
}

type backendInfo struct {
	Pod       string  `json:"pod"`
	IP        string  `json:"ip"`
	Status    int     `json:"status"`
	LatencyMS float64 `json:"latency_ms"`
	Error     string  `json:"error,omitempty"`
}

type clientInfo struct {
	ForwardedFor   string `json:"x_forwarded_for"`
	RealIP         string `json:"x_real_ip"`
	ForwardedProto string `json:"x_forwarded_proto"`
}

const notConfigured = "não configurado"

func (s *server) collect(r *http.Request) pageData {
	d := pageData{
		App: appInfo{Pod: s.cfg.PodName, IP: s.cfg.PodIP, Node: s.cfg.NodeName, Version: s.cfg.Version},
		Client: clientInfo{
			ForwardedFor:   r.Header.Get("X-Forwarded-For"),
			RealIP:         r.Header.Get("X-Real-IP"),
			ForwardedProto: r.Header.Get("X-Forwarded-Proto"),
		},
		DemoMessage: s.cfg.DemoMessage,
	}
	if d.DemoMessage == "" {
		d.DemoMessage = notConfigured
	}
	d.Backend, d.Raw = s.callWhoami(r.Context())
	return d
}

// callWhoami chama o backend interno e devolve o resumo e o corpo cru.
func (s *server) callWhoami(ctx context.Context) (backendInfo, string) {
	var info backendInfo
	start := time.Now()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, s.cfg.WhoamiURL, nil)
	if err != nil {
		info.Error = err.Error()
		return info, ""
	}
	resp, err := s.client.Do(req)
	elapsed := time.Since(start)
	info.LatencyMS = float64(elapsed.Microseconds()) / 1000
	if err != nil {
		s.metrics.backendDuration.WithLabelValues("error").Observe(elapsed.Seconds())
		s.log.Warn("falha ao chamar o whoami", "err", err, "latency_ms", info.LatencyMS)
		info.Error = err.Error()
		return info, ""
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, maxBackendBody))
	s.metrics.backendDuration.WithLabelValues(resultLabel(resp.StatusCode)).Observe(elapsed.Seconds())
	info.Status = resp.StatusCode
	raw := string(body)
	info.Pod, info.IP = parseWhoami(raw)
	return info, raw
}

func resultLabel(code int) string {
	if code >= 200 && code < 400 {
		return "ok"
	}
	return "http_error"
}

// parseWhoami extrai "Hostname" e o primeiro IP não-loopback do formato
// texto do traefik/whoami.
func parseWhoami(raw string) (host, ip string) {
	sc := bufio.NewScanner(strings.NewReader(raw))
	for sc.Scan() {
		k, v, ok := strings.Cut(sc.Text(), ":")
		if !ok {
			continue
		}
		v = strings.TrimSpace(v)
		switch k {
		case "Hostname":
			if host == "" {
				host = v
			}
		case "IP":
			if ip == "" && v != "127.0.0.1" && v != "::1" {
				ip = v
			}
		}
	}
	return host, ip
}

// ---------- handlers ----------

func (s *server) handleIndex(w http.ResponseWriter, r *http.Request) {
	d := s.collect(r)
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	if err := s.tmpl.Execute(w, d); err != nil {
		s.log.Error("erro ao renderizar template", "err", err)
	}
}

func (s *server) handleAPI(w http.ResponseWriter, r *http.Request) {
	d := s.collect(r)
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	if d.Backend.Error != "" {
		w.WriteHeader(http.StatusBadGateway)
	}
	_ = json.NewEncoder(w).Encode(d) // uma linha só, sem indentação
}

func (s *server) handleHealthz(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	fmt.Fprintln(w, "ok")
}

func (s *server) handleReadyz(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	if s.shuttingDown.Load() {
		http.Error(w, "encerrando", http.StatusServiceUnavailable)
		return
	}
	if err := s.ready.get(r.Context()); err != nil {
		http.Error(w, "whoami indisponível: "+err.Error(), http.StatusServiceUnavailable)
		return
	}
	fmt.Fprintln(w, "ok")
}

func (s *server) checkBackend(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, s.cfg.WhoamiURL, nil)
	if err != nil {
		return err
	}
	resp, err := s.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, maxBackendBody))
	if resp.StatusCode >= 500 {
		return fmt.Errorf("status %d", resp.StatusCode)
	}
	return nil
}

// readinessCache guarda o resultado da checagem do backend por um TTL curto,
// para que probes frequentes de várias réplicas não martelem o whoami.
type readinessCache struct {
	mu      sync.Mutex
	ttl     time.Duration
	check   func(context.Context) error
	checked time.Time
	err     error
}

func (c *readinessCache) get(ctx context.Context) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if !c.checked.IsZero() && time.Since(c.checked) < c.ttl {
		return c.err
	}
	c.err = c.check(ctx)
	c.checked = time.Now()
	return c.err
}

// ---------- middlewares ----------

func (s *server) securityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Content-Security-Policy", contentSecurityPolicy)
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
		h.Set("Cross-Origin-Opener-Policy", "same-origin")
		next.ServeHTTP(w, r)
	})
}

// accessLog registra cada requisição em JSON. Probes e scrape vão em nível
// debug para não poluir o Loki.
func (s *server) accessLog(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(rec, r)
		level := slog.LevelInfo
		switch r.URL.Path {
		case "/healthz", "/readyz", "/metrics":
			level = slog.LevelDebug
		}
		s.log.Log(r.Context(), level, "request",
			"method", r.Method,
			"path", r.URL.Path,
			"status", rec.status,
			"duration_ms", float64(time.Since(start).Microseconds())/1000,
			"remote_addr", r.RemoteAddr,
			"x_forwarded_for", r.Header.Get("X-Forwarded-For"),
			"user_agent", r.UserAgent(),
		)
	})
}
