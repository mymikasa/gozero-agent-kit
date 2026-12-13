---
name: go-docker-compose
description: >-
  Use this skill when creating, modifying, or reviewing Dockerfile, .dockerignore,
  or Docker Compose files (compose.yaml / compose.test.yaml / docker-compose*.yml)
  for this custom go-zero API service (GORM + MySQL + Redis). Enforces reproducible
  multi-stage builds, non-root runtime security, conf.UseEnv() secret injection,
  graceful SIGTERM shutdown, Compose v2 healthchecks, and isolated dev/test stacks.
---

# Docker & Docker Compose Specification (Go-Zero API)

> **Authority**: Aligns with Principle VIII of [.specify/memory/constitution.md](../../../.specify/memory/constitution.md).
> **Golden Templates**: Refer to [examples/dockerfile-and-compose.md](./examples/dockerfile-and-compose.md) for production-ready `Dockerfile`, `.dockerignore`, and `compose.yaml` templates.

---

## 1. Dockerfile Standards

1. **Multi-Stage Build & Full Patch-Pinned Versions**:
   - Always use multi-stage builds (`builder` -> minimal `runtime`).
   - Pin explicit **full patch versions** aligned with `go.mod` (e.g. `golang:1.27.5-alpine3.24`, `alpine:3.24`) and verify each tag exists in the registry before use. **Never** use `:latest`.
2. **Dependency Layer Caching**:
   - Copy `go.mod` and `go.sum` and run `go mod download` **before** `COPY . .` so source edits do not invalidate the dependency layer.
3. **Static Binary Build Flags**:
   - Build with `CGO_ENABLED=0 GOOS=linux` and `-trimpath -ldflags="-s -w"`.
   - Support multi-arch builds cleanly (`TARGETOS` / `TARGETARCH` when using Buildx).
4. **Minimal Runtime & Timezone Alignment**:
   - Runtime image (`alpine` or `distroless`) MUST include `ca-certificates` (for HTTPS / TLS SMTP) and `tzdata` with `ENV TZ=Asia/Shanghai` (or the service's configured timezone).
   - Ensure **application container `TZ`**, **MySQL container `TZ`**, and **DSN `loc`** all use the exact same timezone to prevent datetime offset drift.
   - **Never** ship Go toolchains, source code, `.git`, or debug shells into production images.
5. **Non-Root Security & Runtime-Only Config**:
   - Create and switch to a dedicated non-root user (`USER appuser`, e.g. uid `10001`) before `ENTRYPOINT`.
   - **Never** bake `etc/` containing dev/prod secrets or `.env` files into any image layer; mount configuration read-only (`:ro`) at runtime and inject secrets via environment variables.
   - When go-zero YAML uses `${VAR}` placeholders, the entrypoint MUST load config with `conf.MustLoad(*configFile, &c, conf.UseEnv())`. Secrets containing literal `$` MUST be passed via environment variables (not YAML literals).
6. **Graceful Shutdown & Exec Form**:
   - Always use **exec-form** `ENTRYPOINT ["/app/server", "-f", "/app/etc/app-api.yaml"]` (never shell-form `CMD ./server ...`) so PID 1 receives `SIGTERM` directly and go-zero drains in-flight requests cleanly (exit code `0`).
   - Define `EXPOSE` matching the configured API port.
7. **Mandatory `.dockerignore`**:
   - Exclude `.git`, `.agents`, `.specify`, `docs`, `*.log`, **all `.env*`**, `etc/` (when it holds secrets), local binaries, `tmp`, and IDE folders to keep build context fast and leak-free.

---

## 2. Docker Compose Standards

1. **Compose v2 & Distinct Project Names**:
   - Prefer `compose.yaml` (and `compose.test.yaml` for integration tests) and **omit the obsolete top-level `version:` key**.
   - Every Compose file in the same directory MUST declare a distinct top-level **`name:`** (e.g. `name: <app>` vs `name: <app>-test`) so dev and test stacks can run concurrently without recreating each other's `mysql`/`redis` containers.
2. **Healthchecks for Dependencies AND App Service**:
   - Every stateful dependency (`mysql`, `redis`, etc.) MUST define an explicit `healthcheck` (`mysqladmin ping` over TCP, `redis-cli ping`).
   - The **application service (`api`)** MUST also define a `healthcheck`. If no HTTP probe endpoint exists, use Alpine's built-in `["CMD", "nc", "-z", "127.0.0.1", "<port>"]` — do **not** install `curl`.
   - Application services MUST depend on stateful dependencies via `depends_on: <svc>: condition: service_healthy`.
3. **Secrets & Environment Hygiene**:
   - Never hardcode real/production secrets in Compose files. Use `${VAR:-local_dev_default}` placeholders paired with a tracked `.env.example` (and ensure `.env` is in `.gitignore`).
4. **Networking, Persistence & Initialization**:
   - Put services on an explicit project bridge network (`networks:`).
   - Persist local dev state in named volumes (`mysql_data`, `redis_data`).
   - Mount `./migrations:/docker-entrypoint-initdb.d:ro` on MySQL for zero-step local bootstrap.
5. **Shared Network Namespace (`network_mode: "service:<target>"`)**:
   - When a sidecar (e.g., local Mailpit needing loopback `127.0.0.1` SMTP) uses `network_mode: "service:api"`, follow these four hard rules:
     1. Do **not** declare `networks:` on the sidecar service (Compose rejects `network_mode` + `networks` together).
     2. Publish the sidecar's host `ports:` on the target (`api`) service instead.
     3. Never `stop`/`start`/`restart` the target (`api`) service alone — the sidecar loses its network namespace while still appearing `healthy`.
     4. Always recreate both together via `docker compose up -d`.
6. **Operational Hygiene**:
   - Configure log rotation (`logging: driver: json-file`, `max-size: "10m"`, `max-file: "3"`).
   - Use `restart: unless-stopped` for local/staging services; omit auto-restart for `compose.test.yaml` (which uses `tmpfs` and non-conflicting host ports).

---

## 3. Verification Checklist

Before completing containerization changes:
- [ ] Every Compose file in the repo (`compose.yaml`, `compose.test.yaml`, etc.) passes `docker compose -f <file> config -q` with zero warnings.
- [ ] `docker build` succeeds cleanly with full patch-pinned tags (zero `:latest`).
- [ ] `.dockerignore` excludes `.git`, `.env*`, secret-bearing `etc/`, docs, and local build artifacts; built image contains neither `etc/` nor `.env`.
- [ ] `docker run --rm --entrypoint id <image>` reports a non-root user (not `uid=0`).
- [ ] Every stateful dependency AND the `api` service define a `healthcheck`; all `depends_on` use `condition: service_healthy`.
- [ ] `docker stop` exits cleanly with code `0` (exec-form `ENTRYPOINT` handles `SIGTERM`).
- [ ] No real credentials or production secrets are hardcoded in `Dockerfile` or Compose files.
