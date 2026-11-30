# Local Development Rules

## Supported Run Paths
DCG supports two equal ways to run the service and the demo locally:

1. **Native (host services)**: `packaging/local` launcher or `spring-boot:run` (see "UI/security smoke"), against a
   PostgreSQL or SQLite on the host. The service listens on `http://localhost:8080`. This
   path stays fully supported and must never require Docker.
2. **Docker Compose**: `docker compose -f docker-compose.yml up -d --build` (see
   `docs/quickstart-compose.md`). Officially supported on:
   - macOS ARM64 (Apple Silicon) with Docker Desktop
   - Windows 11 with WSL2 (linux/amd64) and Docker Desktop's WSL2 backend
   The contract-service is published on host port `8090` by default
   (`${DCG_SERVICE_PORT:-8090}`). The container still listens on `8080`.
   Its PostgreSQL is published on `127.0.0.1:5433` (`${DCG_POSTGRES_PORT:-5433}`), so it never
   clashes with a native Postgres or the IEMS stack on `5432`. Inside Docker it is still `5432`.
   All Compose host ports bind to `127.0.0.1` only.
   The advisory shadow-inference model is added with the override file:
   `docker compose -f docker-compose.yml -f docker-compose.shadow-inference.yml up -d --build`.
   Every base image used by the Compose path must publish both `linux/amd64` and
   `linux/arm64` (checked by `scripts/ci/check-image-arch.sh`).

## Hard Constraints
- `./mvnw test` must pass on a machine **without** Docker installed or running.
- Testcontainers is not allowed. No unit or integration test may depend on a container runtime.
- Docker is for running the service and demo, never for the Maven test suite.

## Required Local Services
- PostgreSQL running locally (example: `localhost:5432`).
- SQLite available via JDBC (file-based, no external service).

## Standard Local Postgres Defaults
- Host: `localhost`
- Port: `5432`
- Database (default for tests): `postgres`
- Username/password must be provided from local env or JVM properties.

## Local Environment Variables
- `TEST_POSTGRES_JDBC_URL` (example: `jdbc:postgresql://localhost:5432/postgres`)
- `TEST_POSTGRES_USERNAME`
- `TEST_POSTGRES_PASSWORD`

Optional inline JVM properties (equivalent):
- `-Dtest.postgres.jdbc-url=...`
- `-Dtest.postgres.username=...`
- `-Dtest.postgres.password=...`

## Allowed Test Strategy
- Unit tests:
  - must not require Docker.
  - may use local SQLite and local Postgres.
- Integration tests:
  - must run against local service + local Postgres/SQLite.
  - any auth/network failure scenario should be simulated locally (bad role, bad port, schema mismatch).

## Disallowed Patterns
- Any `org.testcontainers` dependency.
- Any test path that depends on container runtime.
- Any build, test or native-path doc/command that assumes Docker is installed. Docker
  commands belong only in the Compose path docs and scripts.

## Canonical Commands

Build:
```bash
./mvnw -pl contract-service -am -DskipTests test-compile
```

Run Postgres-path tests:
```bash
./mvnw -pl contract-service -am \
  -Dtest=CheckRunStorePostgresPathTest,CheckControllerPostgresSuccessIntegrationTest,CheckControllerPostgresAuthFailureIntegrationTest,CheckControllerPostgresNetworkFailureIntegrationTest,CheckControllerPostgresSchemaMismatchIntegrationTest \
  -Dsurefire.failIfNoSpecifiedTests=false \
  test
```

Run full service tests:
```bash
./mvnw -pl contract-service -am -Dsurefire.failIfNoSpecifiedTests=false test
```

UI/security smoke (local):
```bash
cd contract-service
APP_UI_ENABLED=true APP_SECURITY_ENABLED=false ../mvnw spring-boot:run
# open http://localhost:8080/ui
```

## Expected Log Behavior
- For failure-mode tests, ERROR logs are expected (auth/network/schema mismatch).
- Test success is determined by Maven summary:
  - `Failures: 0`
  - `Errors: 0`
  - `BUILD SUCCESS`

## Data and Secrets Rules
- Never commit real credentials.
- Never hardcode passwords in source files.
- Use env variables for local secrets.
- Sanitize JDBC URLs in logs when credentials are present.

## Operational Readiness Rules
- Every new backend behavior requires:
  - unit test
  - integration test
  - updated docs if config/endpoint behavior changes
- Every user-facing error path must return structured API error payloads.

## Definition of Local-Ready
- A developer can, without Docker:
  - set three Postgres env vars,
  - run backend tests (`./mvnw test`),
  - run the service locally,
  - access API/UI on `http://localhost:8080`.
- A developer with Docker Desktop (macOS ARM64 or WSL2 amd64) can additionally:
  - run `docker compose -f docker-compose.yml up -d --build`,
  - get `UP` from `http://localhost:8090/actuator/health`.
