# Quickstart (Docker Compose, <10 Minutes)

This is the fastest "fresh machine" path for running Data Contract Governance with:

- `contract-service`
- PostgreSQL (host port `127.0.0.1:5433`, set with `DCG_POSTGRES_PORT`; `5432` inside Docker)
- sample contracts mounted from `./contracts`

This is a reproducible **local demo** only. It publishes ports to the local host and uses
demo credentials from an ignored local environment file; it is not a production deployment.

## 1) Prerequisites

1. Docker Desktop is installed and running. Supported hosts: macOS ARM64 (Apple Silicon) and
   Windows 11 WSL2 (linux/amd64, Docker Desktop WSL2 backend; run the commands inside the WSL2
   shell).
2. You are in the repository root.

The Compose path is optional. The native path in `quickstart-local.md` (port 8080) does not
need Docker, and `./mvnw test` never needs Docker. See `LOCAL_DEV_RULES.md`.

## 2) One-Command Start

```bash
cd /path/to/data-contract-governance
bash scripts/demo/run-compose-demo.sh
```

What the script does:

1. Creates local-only `.env.live-demo` from `config/compose.live-demo.env.example` if missing.
2. Builds and starts the compose stack.
3. Waits for `/actuator/health`.
4. Submits a sample compatibility check (`orders.created`, `v1 -> v2`).
5. Prints UI and API URLs.

Expected first run time on a fresh machine:

- 4 to 10 minutes (depends on image pull/build speed).

Low-bandwidth mode (recommended on hotspot/4G):

```bash
DCG_COMPOSE_PULL_POLICY=never \
DCG_COMPOSE_BUILD_ENABLED=false \
bash scripts/demo/run-compose-demo.sh
```

Notes:

- `DCG_COMPOSE_PULL_POLICY=never` avoids pulling newer images.
- `DCG_COMPOSE_BUILD_ENABLED=false` skips local rebuild during startup.

## 3) Open the App

- UI: `http://localhost:8090/ui`
- Swagger: `http://localhost:8090/swagger-ui/index.html`

The initial local-demo credentials are in `.env.live-demo`, created from `config/compose.live-demo.env.example`:

- Username: the value of `DCG_APP_USERNAME` in your local `.env.live-demo`
- Password: the value of `DCG_APP_PASSWORD` in your local `.env.live-demo`

## 4) Manual Path (if you prefer explicit commands)

```bash
cp config/compose.live-demo.env.example .env.live-demo
# Edit .env.live-demo and set your DCG_DB_* and DCG_APP_* values.
docker compose --env-file .env.live-demo -f docker-compose.yml up --build -d
curl -fsS http://localhost:8090/actuator/health
```

Submit a sample check run:

Set `DCG_APP_USERNAME` and `DCG_APP_PASSWORD` in your shell to the values from
`.env.live-demo` before running this command.

```bash
auth_header="Authorization: Basic $(printf '%s' "${DCG_APP_USERNAME:?Set DCG_APP_USERNAME}:${DCG_APP_PASSWORD:?Set DCG_APP_PASSWORD}" | base64)"
curl -fsS -H "$auth_header" \
  -H "Content-Type: application/json" \
  -d '{
    "contractId":"orders.created",
    "baseVersion":"v1",
    "candidateVersion":"v2",
    "mode":"BACKWARD",
    "commitSha":"compose-manual",
    "triggeredBy":"compose-quickstart"
  }' \
  http://localhost:8090/checks
```

## Using OIDC with Compose

By default every Compose file sets `APP_SECURITY_EVIDENCE_AUTH_MODE=DISABLED`, so the stack
starts with no identity provider. In that mode `/checks/evidence` rejects every request
(evidence ingestion is off), and the service logs one `WARN` line at startup saying the
setting is for local demo only. Compatibility checks, the UI and the API still work.

To turn on OIDC evidence ingestion, set these variables in your local env file (for example
`.env.live-demo`). The first three are passed through by `docker-compose.yml`:

| Variable | Value | Maps to |
|---|---|---|
| `APP_SECURITY_EVIDENCE_AUTH_MODE` | `OIDC` | `app.security.evidence-auth.mode` |
| `APP_SECURITY_EVIDENCE_OIDC_ISSUER_URI` | your issuer, e.g. `https://token.actions.githubusercontent.com` | `app.security.evidence-auth.oidc.issuer-uri` |
| `APP_SECURITY_EVIDENCE_OIDC_AUDIENCE` | the audience your tokens carry, e.g. `dcg-evidence` | `app.security.evidence-auth.oidc.audience` |

OIDC mode also refuses to start without a trusted-issuers list that contains the issuer and
at least one contract authorization rule. Those are lists, so supply them in a
`docker-compose.override.yml` (Compose loads it automatically; keep it out of git):

```yaml
services:
  contract-service:
    environment:
      APP_SECURITY_EVIDENCEAUTH_OIDC_TRUSTEDISSUERS_0: https://token.actions.githubusercontent.com
      APP_SECURITY_EVIDENCEAUTH_OIDC_CONTRACTAUTHORIZATIONS_0_CONTRACTID: orders.created
      APP_SECURITY_EVIDENCEAUTH_OIDC_CONTRACTAUTHORIZATIONS_0_REPOSITORIES_0: your-org/your-repo
      APP_SECURITY_EVIDENCEAUTH_OIDC_CONTRACTAUTHORIZATIONS_0_BRANCHES_0: refs/heads/main
```

The service fetches the issuer's discovery document at startup, so the container needs
outbound HTTPS to the issuer. The full property list is in
`config/evidence-oidc.properties.example`.

## 5) Stop

```bash
docker compose --env-file .env.live-demo -f docker-compose.yml down
```

Reset DB volume too:

```bash
docker compose --env-file .env.live-demo -f docker-compose.yml down -v
```

## 6) Reproducibility check

Before changing the Compose files, validate that Docker can resolve the exact stack without
starting it:

```bash
docker compose --env-file .env.live-demo -f docker-compose.yml config >/dev/null
```

Supported tool and database versions are listed in the [support policy](support-policy.md).
For production deployment constraints, including MySQL provider validation, read
[production limitations](production-limitations.md).
