# syntax=docker/dockerfile:1

# ---------- build ----------
# --platform=$BUILDPLATFORM: o compilador roda nativo na máquina de build e
# faz cross-compile para TARGETOS/TARGETARCH (buildx multi-arch sem QEMU).
FROM --platform=$BUILDPLATFORM golang:1.27.4-trixie AS build

ARG TARGETOS=linux
ARG TARGETARCH=amd64
ARG VERSION=dev

WORKDIR /src

COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download

COPY . .
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags="-s -w -X main.version=${VERSION}" -o /out/web .

# ---------- runtime ----------
# distroless static (Debian 13): sem shell nem gerenciador de pacotes; a tag
# nonroot já define o usuário 65532. Não grava nada em disco, então funciona
# com readOnlyRootFilesystem.
FROM gcr.io/distroless/static-debian13:nonroot

ARG VERSION=dev
LABEL org.opencontainers.image.source="https://github.com/eulerazevedo/kubeadm-gitops-aws" \
      org.opencontainers.image.title="kubeadm-gitops-aws web" \
      org.opencontainers.image.version="${VERSION}"

COPY --from=build /out/web /web

USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/web"]
