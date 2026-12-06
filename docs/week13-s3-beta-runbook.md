# Week 13: S3 Beta Stabilization Runbook

- Plan ID: `PLAN-2026-W13-S3-BETA`
- Status: `Published`
- Published date: `2026-05-23`
- Scope: Docker-only smoke testing, S3 beta hardening, operator docs, onboarding-ready curls
- Exit target: `S3 beta published`
- Launch post: `docs/week13-s3-beta-launch-post.md`
- User onboarding session: `docs/week13-s3-beta-onboarding-session.md`

## 1. Docker Credentials

The compose stack uses HTTP Basic auth when `APP_SECURITY_ENABLED=true`.

- App UI/API username: `dcg-compose-admin`
- App UI/API password: `dcg-compose-demo-password`
- UI: `http://localhost:8090/ui`
- Swagger: `http://localhost:8090/swagger-ui/index.html`

Postgres runs in Docker and is separate from local Postgres or pgAdmin state.

- Host: `localhost`
- Port: `5433` (host side of the Compose stack; `DCG_POSTGRES_PORT`)
- Database: `contracts`
- Username: `contracts_app`
- Password: `change-me`
- Schema: `dcg_prod`

If pgAdmin is broken locally, inspect the Docker database directly:

```bash
docker exec dcg-postgres psql -U contracts_app -d contracts \
  -c "select count(*) as check_runs from dcg_prod.check_runs;" \
  -c "select count(*) as logs from dcg_prod.check_run_logs;" \
  -c "select count(*) as audit_logs from dcg_prod.audit_logs;"
```

## 2. Start Docker Stack

```bash
cp config/compose.s3-beta.env.example .env.s3-beta
chmod 600 .env.s3-beta
docker compose --env-file .env.s3-beta -f docker-compose.yml up --build -d
docker compose --env-file .env.s3-beta -f docker-compose.yml ps
```

`.env.s3-beta` is ignored by Git. It is the same file that `docs/how-to-s3-beta.md` and
`scripts/demo/run-s3-beta-demo.sh` use.

Health is intentionally public:

```bash
curl -fsS http://localhost:8090/actuator/health
```

## 3. Docker API Smoke Curls

```bash
export BASE_URL="http://localhost:8090"
export DCG_AUTH_USER="${DCG_AUTH_USER:-dcg-compose-admin}"
export DCG_AUTH_PASSWORD="${DCG_AUTH_PASSWORD:-dcg-compose-demo-password}"
export CONTRACT_ID="payments.completed.$(date +%s)"
```

Submit a check against the seeded sample contract:

```bash
RUN_ID="$(
  curl -fsS -u "$DCG_AUTH_USER:$DCG_AUTH_PASSWORD" \
    -X POST "$BASE_URL/checks" \
    -H "Content-Type: application/json" \
    -d '{
      "contractId": "orders.created",
      "baseVersion": "v1",
      "candidateVersion": "v2",
      "mode": "BACKWARD",
      "commitSha": "docker-check-001",
      "triggeredBy": "docker-curl"
    }' \
  | sed -n 's/.*"runId"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
)"
echo "$RUN_ID"
```

Fetch the check and logs:

```bash
curl -fsS -u "$DCG_AUTH_USER:$DCG_AUTH_PASSWORD" "$BASE_URL/checks/$RUN_ID"
curl -fsS -u "$DCG_AUTH_USER:$DCG_AUTH_PASSWORD" "$BASE_URL/checks/$RUN_ID/logs"
```

Create a new contract:

```bash
curl -fsS -u "$DCG_AUTH_USER:$DCG_AUTH_PASSWORD" \
  -X POST "$BASE_URL/contracts" \
  -H "Content-Type: application/json" \
  -d "{
    \"contractId\": \"$CONTRACT_ID\",
    \"ownerTeam\": \"payments-platform\",
    \"domain\": \"finance\",
    \"compatibilityMode\": \"BACKWARD\",
    \"policyPack\": \"baseline\",
    \"initialVersion\": \"v1\",
    \"schema\": {
      \"type\": \"object\",
      \"properties\": {
        \"paymentId\": { \"type\": \"string\" },
        \"amount\": { \"type\": \"number\" },
        \"currency\": { \"type\": \"string\" }
      },
      \"required\": [\"paymentId\", \"amount\"]
    }
  }"
```

Add a compatible version and read it back:

```bash
curl -fsS -u "$DCG_AUTH_USER:$DCG_AUTH_PASSWORD" \
  -X POST "$BASE_URL/contracts/$CONTRACT_ID/versions" \
  -H "Content-Type: application/json" \
  -d '{
    "version": "v2",
    "schema": {
      "type": "object",
      "properties": {
        "paymentId": { "type": "string" },
        "amount": { "type": "number" },
        "currency": { "type": "string" },
        "region": { "type": "string" }
      },
      "required": ["paymentId", "amount"]
    }
  }'

curl -fsS -u "$DCG_AUTH_USER:$DCG_AUTH_PASSWORD" "$BASE_URL/contracts/$CONTRACT_ID"
curl -fsS -u "$DCG_AUTH_USER:$DCG_AUTH_PASSWORD" "$BASE_URL/contracts/$CONTRACT_ID/versions/v2"
```

## 4. S3 Beta Smoke

Create and harden a tiny S3 test bucket from the host:

```bash
scripts/aws/s3-artifact-demo.sh setup --profile dcg-s3 --region ap-south-1
source /tmp/dcg-s3-demo.env
```

The setup command enables Block Public Access, bucket-owner-enforced object ownership, SSE-S3 default encryption, and bucket versioning.

Start the same Docker service against S3. Provide AWS credentials to the container through environment variables or a runtime IAM role; do not commit secrets.

```bash
export CONTRACTS_ROOT="/tmp/dcg-contracts-cache"
export CONTRACTS_ARTIFACT_BACKEND="s3"
export CONTRACTS_ARTIFACT_S3_BUCKET="$DCG_S3_BUCKET"
export CONTRACTS_ARTIFACT_S3_REGION="$AWS_REGION"
export CONTRACTS_ARTIFACT_S3_PREFIX="$DCG_S3_PREFIX"
export CONTRACTS_ARTIFACT_S3_FALLBACK_ENABLED="false"
export CONTRACTS_ARTIFACT_S3_LOCAL_CACHE_ROOT="/tmp/dcg-contracts-cache"
export CONTRACTS_ARTIFACT_S3_SERVER_SIDE_ENCRYPTION="AES256"

docker compose --env-file .env.s3-beta -f docker-compose.yml up --build -d
curl -fsS "$DCG_SERVICE_URL/actuator/health"
scripts/aws/s3-artifact-demo.sh seed-contract
scripts/aws/s3-artifact-demo.sh verify
```

Expected S3 artifact keys:

```text
contracts/<contract-id>/metadata.yaml
contracts/<contract-id>/versions/v1/schema.json
contracts/<contract-id>/versions/v1/schema.sha256
contracts/<contract-id>/versions/v2/schema.json
contracts/<contract-id>/versions/v2/schema.sha256
```

Cleanup after the smoke:

```bash
scripts/aws/s3-artifact-demo.sh cleanup --yes
```

## 5. Weekly Success Metrics

Track these every week during beta:

- Product: activated users, returning users, time-to-first-check
- Quality: test pass rate, escaped defects, migration failures
- Reliability: p95 API latency, queue delay, error rate
- Community: stars, discussions, external contributors, docs clarity feedback

## 6. Launch Package

- Launch post: `docs/week13-s3-beta-launch-post.md`
- User onboarding session: `docs/week13-s3-beta-onboarding-session.md`
- Demo script: `scripts/aws/s3-artifact-demo.sh`
- README entry point: `README.md`

## 7. Verification Snapshot

Latest focused verification on `2026-05-23`:

```text
./mvnw -pl contract-service -am \
  -Dtest=ArtifactStoreBackendSelectionTest,S3ArtifactStoreTest,ArtifactKeyStrategyTest,CheckRunnerIntegrationTest \
  -Dsurefire.failIfNoSpecifiedTests=false \
  test

BUILD SUCCESS
Tests run: 12, Failures: 0, Errors: 0, Skipped: 0
```

## 8. Exit Checklist

- [x] Operational runbook published.
- [x] Docker API smoke curls documented.
- [x] S3 beta smoke flow documented.
- [x] Bucket hardening defaults documented.
- [x] Failure-mode tests present for blank bucket config, S3 write failure rollback, and read fallback.
- [x] Launch post drafted and published.
- [x] User onboarding session guide published.
- [x] Focused S3 beta test slice passed with zero failures and zero skips.
- [x] S3 beta published.
