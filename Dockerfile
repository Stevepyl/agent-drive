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

COPY cmd/drive9-server ./cmd/drive9-server
COPY cmd/drive9-migration ./cmd/drive9-migration
COPY internal ./internal
COPY pkg ./pkg

FROM builder AS server-build

RUN make build-server \
    GOOS="${TARGETOS}" \
    GOARCH="${TARGETARCH}" \
    SERVER_BIN=/out/drive9-server \
    VERSION="${VERSION}" \
    GIT_HASH="${GIT_HASH}" \
    GIT_BRANCH="${GIT_BRANCH}" \
    BUILD_TIME="${BUILD_TIME}"

FROM builder AS migration-build

RUN make build-migration \
    GOOS="${TARGETOS}" \
    GOARCH="${TARGETARCH}" \
    MIGRATION_BIN=/out/drive9-migration \
    VERSION="${VERSION}" \
    GIT_HASH="${GIT_HASH}" \
    GIT_BRANCH="${GIT_BRANCH}" \
    BUILD_TIME="${BUILD_TIME}" \
 && go version -m /out/drive9-migration

FROM scratch AS migration

ARG VERSION=dev
ARG GIT_HASH=unknown
ARG BUILD_TIME=unknown

LABEL org.opencontainers.image.title="drive9-migration" \
      org.opencontainers.image.description="Drive9 EBS migration worker" \
      org.opencontainers.image.source="https://github.com/Stevepyl/agent-drive" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${GIT_HASH}" \
      org.opencontainers.image.created="${BUILD_TIME}"

COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=migration-build /out/drive9-migration /drive9-migration

STOPSIGNAL SIGTERM
ENTRYPOINT ["/drive9-migration"]

FROM public.ecr.aws/docker/library/alpine:3.19 AS server
RUN apk add --no-cache ca-certificates ffmpeg \
    && addgroup -g 65532 -S drive9 \
    && adduser -u 65532 -S -G drive9 -h /data drive9 \
    && mkdir -p /data \
    && chown -R drive9:drive9 /data

COPY --from=server-build /out/drive9-server /drive9-server

# Run as an unprivileged user: the server only needs its local object-store and
# scratch directories, so a server-side file read or container-level compromise
# must not double as root on the host.
USER 65532:65532

ENV DRIVE9_S3_DIR=/data/s3 \
    HOME=/data

EXPOSE 9009

ENTRYPOINT ["/drive9-server"]
