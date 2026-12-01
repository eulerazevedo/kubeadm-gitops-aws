// Comando web: serviço público da demonstração kubeadm-gitops-aws.
//
// Fluxo: cliente → F5 NGINX Ingress → web (este binário) → whoami (backend interno).
// A resposta mostra qual pod de cada camada atendeu, para evidenciar o
// balanceamento e o spread entre nós durante a demonstração.
package main

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

// version é injetada no build via -ldflags "-X main.version=...".
// A variável de ambiente APP_VERSION, quando definida, tem precedência.
var version = "dev"

func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: logLevel()}))
	slog.SetDefault(logger)

	cfg := loadConfig()
	app := newServer(cfg, logger)

	srv := &http.Server{
		Addr:              ":" + cfg.Port,
		Handler:           app.routes(),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      15 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    64 << 10,
		ErrorLog:          slog.NewLogLogger(logger.Handler(), slog.LevelWarn),
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT)
	defer stop()

	errCh := make(chan error, 1)
	go func() {
		logger.Info("servidor iniciado", "addr", srv.Addr, "whoami_url", cfg.WhoamiURL, "version", cfg.Version)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
		close(errCh)
	}()

	select {
	case err := <-errCh:
		if err != nil {
			logger.Error("falha ao iniciar o servidor", "err", err)
			os.Exit(1)
		}
		return
	case <-ctx.Done():
	}

	// Desligamento gracioso: primeiro sinaliza "não pronto" para que o
	// endpoint saia do Service (kube-proxy e NGINX param de enviar tráfego),
	// depois espera as requisições em andamento terminarem. Assim nenhuma
	// requisição se perde no drain de um nó ou num rollout.
	app.shuttingDown.Store(true)
	logger.Info("SIGTERM recebido, iniciando drain", "delay", cfg.ShutdownDelay.String())
	time.Sleep(cfg.ShutdownDelay)

	shutdownCtx, cancel := context.WithTimeout(context.Background(), cfg.ShutdownTimeout)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		logger.Error("erro no desligamento", "err", err)
		os.Exit(1)
	}
	logger.Info("servidor encerrado")
}

type config struct {
	Port            string
	WhoamiURL       string
	Version         string
	PodName         string
	PodIP           string
	NodeName        string
	DemoMessage     string
	ShutdownDelay   time.Duration
	ShutdownTimeout time.Duration
}

func loadConfig() config {
	host, _ := os.Hostname()
	return config{
		Port:            env("PORT", "8080"),
		WhoamiURL:       env("WHOAMI_URL", "http://whoami:80"),
		Version:         env("APP_VERSION", version),
		PodName:         env("POD_NAME", host),
		PodIP:           env("POD_IP", ""),
		NodeName:        env("NODE_NAME", ""),
		DemoMessage:     os.Getenv("DEMO_MESSAGE"),
		ShutdownDelay:   durationEnv("SHUTDOWN_DELAY", 5*time.Second),
		ShutdownTimeout: durationEnv("SHUTDOWN_TIMEOUT", 20*time.Second),
	}
}

func env(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func durationEnv(key string, fallback time.Duration) time.Duration {
	if v := os.Getenv(key); v != "" {
		if d, err := time.ParseDuration(v); err == nil {
			return d
		}
	}
	return fallback
}

func logLevel() slog.Level {
	var l slog.Level
	if err := l.UnmarshalText([]byte(os.Getenv("LOG_LEVEL"))); err != nil {
		return slog.LevelInfo
	}
	return l
}
