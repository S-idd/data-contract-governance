# Shadow-inference API v1 contract fixtures

Recorded request/response pairs for the advisory shadow-inference endpoint that DCG calls
(`HttpShadowInferenceGateway`). Every response here was captured from the real server, not
written by hand. `tests/shadow_inference_contract.rs` replays each case against the in-process
router and fails if the status or the response JSON differs, or if a file's SHA-256 differs from
`index.json`.

**v1 is frozen: any change needs a v2 folder.** Do not edit these files to make a test pass.

## Endpoint

- `POST /v1/shadow/predict`
- Request `Content-Type: application/json`; responses are `application/json`.
- Readiness: `GET /health/ready` (200 when the frozen artifacts are loaded and verified).

## Request

| Field | Type | Meaning |
|---|---|---|
| `base_schema` | JSON Schema object | The current schema. |
| `candidate_schema` | JSON Schema object | The proposed schema. |
| `policy_pack` | string | A policy pack declared by the pinned policy file (for example `baseline`). |

## Response (200)

`{"predictions": [ ... ]}` with exactly 3 entries, one per frozen seed model, in seed order
`20260826`, `20260827`, `20260828`:

| Field | Type | Meaning |
|---|---|---|
| `seed` | string | The seed model id. |
| `label` | string | `SAFE`, `WARNING` or `BREAKING`. |
| `probabilities.safe` / `.warning` / `.breaking` | number | Each in [0, 1]; they sum to 1 within 1e-9. |

There is no aggregation across seeds. The probabilities in `response-200.json` are bit-identical
on linux/amd64, linux/arm64 and macOS arm64; parse them with a correctly rounding JSON parser.

## Errors

Every error uses one envelope: `{"error": {"code": "<CODE>", "message": "<text>"}}`.

| Case | Request file | Status | Code |
|---|---|---|---|
| invalid-schema | `invalid-schema.request.json` | 400 | `INVALID_SCHEMA` |
| unsupported-schema | `unsupported-schema.request.json` | 400 | `UNSUPPORTED_SCHEMA` |
| unknown-policy-pack | `unknown-policy-pack.request.json` | 400 | `UNKNOWN_POLICY_PACK` |
| malformed-json | `malformed-json.request.txt` | 400 | `INVALID_REQUEST_JSON` |

Clients should branch on `code`; `message` is for humans.

## Files

- `index.json`: for every case, the request file, response file, expected HTTP status and the
  SHA-256 of both files.
- `request.json` / `response-200.json`: the smoke fixture (Kubernetes `HTTPIngressPath`,
  v1.21.0 to v1.22.0, from
  `data/external/kubernetes-openapi-v1/scored-accepted-v1/kubernetes-accepted-external-manifest-v3.json`),
  the same record used by `scripts/ci/smoke-image.sh` and the frozen-prediction test.
- `<name>.request.json` (or `.request.txt` for malformed JSON) and `<name>.response.json` for each
  error case.

Responses are stored byte-for-byte as the server sent them (compact JSON, no trailing newline).
