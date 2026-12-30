# syntax=docker/dockerfile:1

FROM --platform=$BUILDPLATFORM golang:1.27.5-bookworm AS builder

ARG TARGETOS
ARG TARGETARCH
ARG VERSION=dev
ARG GIT_HASH=unknown
ARG GIT_BRANCH=unknown
ARG BUILD_TIME=unknown

WORKDIR /src

COPY go.mod go.sum Makefile ./
COPY internal/jfsstub ./internal/jfsstub
RUN go mod download

COPY cmd/agent-drive-server ./cmd/agent-drive-server
COPY cmd/agent-drive-migration ./cmd/agent-drive-migration
COPY internal ./internal
COPY pkg ./pkg

FROM builder AS server-build

RUN make build-server \
    GOOS="${TARGETOS}" \
    GOARCH="${TARGETARCH}" \
    SERVER_BIN=/out/agent-drive-server \
    VERSION="${VERSION}" \
    GIT_HASH="${GIT_HASH}" \
    GIT_BRANCH="${GIT_BRANCH}" \
    BUILD_TIME="${BUILD_TIME}"

FROM builder AS migration-build

RUN make build-migration \
    GOOS="${TARGETOS}" \
    GOARCH="${TARGETARCH}" \
    MIGRATION_BIN=/out/agent-drive-migration \
    VERSION="${VERSION}" \
    GIT_HASH="${GIT_HASH}" \
    GIT_BRANCH="${GIT_BRANCH}" \
    BUILD_TIME="${BUILD_TIME}" \
 && go version -m /out/agent-drive-migration

FROM scratch AS migration

ARG VERSION=dev
ARG GIT_HASH=unknown
ARG BUILD_TIME=unknown

LABEL org.opencontainers.image.title="agent-drive-migration" \
      org.opencontainers.image.description="Agent Drive EBS migration worker" \
      org.opencontainers.image.source="https://github.com/Stevepyl/agent-drive" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${GIT_HASH}" \
      org.opencontainers.image.created="${BUILD_TIME}"

COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=migration-build /out/agent-drive-migration /agent-drive-migration

STOPSIGNAL SIGTERM
ENTRYPOINT ["/agent-drive-migration"]

FROM public.ecr.aws/docker/library/alpine:3.19 AS server
RUN apk add --no-cache ca-certificates ffmpeg \
    && addgroup -g 65532 -S agent-drive \
    && adduser -u 65532 -S -G agent-drive -h /data agent-drive \
    && mkdir -p /data \
    && chown -R agent-drive:agent-drive /data

COPY --from=server-build /out/agent-drive-server /agent-drive-server

# Run as an unprivileged user: the server only needs its local object-store and
# scratch directories, so a server-side file read or container-level compromise
# must not double as root on the host.
USER 65532:65532

ENV AGENT_DRIVE_S3_DIR=/data/s3 \
    HOME=/data

EXPOSE 9009

ENTRYPOINT ["/agent-drive-server"]
