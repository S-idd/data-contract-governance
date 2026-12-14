#!/usr/bin/env bash
# Vendors the dcgaimodel shadow-inference API v1 contract fixtures into the contract-service
# test resources, pinned to one dcgaimodel commit.
#
#   scripts/dev/sync-shadow-contract.sh <dcgaimodel-commit>   download, verify, write
#   scripts/dev/sync-shadow-contract.sh --check               re-download at the commit named in
#                                                             SOURCE; fail if the vendored files differ
#
# Every file named in index.json is checked against its sha256 before anything is written.
# The output is a pure function of the commit (SOURCE's date is the commit's committer date),
# so running it twice with the same commit changes nothing.
#
# Needs bash, curl, python3. Set GITHUB_TOKEN to raise the GitHub API rate limit (optional).
# DCG_SHADOW_CONTRACT_REPO overrides the source repository (default S-idd/dcgaimodel).
set -euo pipefail

REPO="${DCG_SHADOW_CONTRACT_REPO:-S-idd/dcgaimodel}"
CONTRACT_PATH="contracts/shadow-inference/v1"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DEST="${ROOT}/contract-service/src/test/resources/shadow-inference-contract/v1"

usage() {
  echo "usage: $0 <40-hex dcgaimodel commit> | --check" >&2
  exit 2
}

die() {
  echo "sync-shadow-contract: $*" >&2
  exit 1
}

[ $# -eq 1 ] || usage

auth=()
if [ -n "${GITHUB_TOKEN:-}" ]; then
  auth=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
fi

fetch() { # <url> <out>
  curl --fail --silent --show-error --location --retry 4 --retry-delay 5 \
    ${auth[@]+"${auth[@]}"} -o "$2" "$1"
}

# Downloads and verifies the contract at <commit> into <dir> (which must exist and be empty).
download() {
  local commit=$1 out=$2 meta
  meta="$(mktemp)"
  fetch "https://api.github.com/repos/${REPO}/commits/${commit}" "$meta" \
    || die "cannot read commit ${commit} from ${REPO}"
  local raw="https://raw.githubusercontent.com/${REPO}/${commit}/${CONTRACT_PATH}"
  fetch "${raw}/index.json" "${out}/index.json" || die "cannot download index.json"
  fetch "${raw}/README.md" "${out}/README.md" || die "cannot download README.md"

  # Names of every request/response file in index.json, one per line (validated as plain names).
  local name
  while IFS= read -r name; do
    fetch "${raw}/${name}" "${out}/${name}" || die "cannot download ${name}"
  done < <(python3 -I - "${out}/index.json" <<'PY'
import json, re, sys
index = json.load(open(sys.argv[1], encoding="utf-8"))
names = set()
for case in index["cases"]:
    for key in ("request", "response"):
        name = case[key]
        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", name):
            sys.exit(f"unsafe file name in index.json: {name!r}")
        names.add(name)
print("\n".join(sorted(names)))
PY
  )

  # Every sha256 in index.json must match the downloaded bytes; nothing else may be present.
  python3 -I - "$out" <<'PY' || die "sha256 verification failed"
import hashlib, json, os, sys
out = sys.argv[1]
index = json.load(open(os.path.join(out, "index.json"), encoding="utf-8"))
if index.get("contract") != "shadow-inference" or index.get("version") != "v1":
    sys.exit("index.json is not the shadow-inference v1 contract")
bad = 0
for case in index["cases"]:
    for key in ("request", "response"):
        name, want = case[key], case[key + "_sha256"]
        got = hashlib.sha256(open(os.path.join(out, name), "rb").read()).hexdigest()
        if got != want:
            print(f"{case['name']}: {name} sha256 {got} != index {want}", file=sys.stderr)
            bad += 1
        else:
            print(f"ok  {name}  {got}")
sys.exit(1 if bad else 0)
PY

  local date
  date="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["commit"]["committer"]["date"])' "$meta")"
  rm -f "$meta"
  {
    echo "repo=${REPO}"
    echo "commit=${commit}"
    echo "path=${CONTRACT_PATH}"
    echo "date=${date}"
  } > "${out}/SOURCE"
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "${work}/v1"

if [ "$1" = "--check" ]; then
  [ -f "${DEST}/SOURCE" ] || die "no ${DEST}/SOURCE; run the sync first"
  commit="$(sed -n 's/^commit=//p' "${DEST}/SOURCE")"
  source_repo="$(sed -n 's/^repo=//p' "${DEST}/SOURCE")"
  [ "$source_repo" = "$REPO" ] || die "SOURCE repo ${source_repo} != ${REPO}"
  [[ "$commit" =~ ^[0-9a-f]{40}$ ]] || die "SOURCE commit is not a full 40-hex sha: ${commit}"
  download "$commit" "${work}/v1"
  if ! diff -r "${work}/v1" "$DEST"; then
    die "vendored fixtures in ${DEST#"${ROOT}"/} differ from ${REPO}@${commit}; re-run: scripts/dev/sync-shadow-contract.sh ${commit}"
  fi
  echo "vendored shadow-inference v1 fixtures match ${REPO}@${commit}"
  exit 0
fi

commit=$1
[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || die "commit must be a full 40-hex sha, got: ${commit}"
download "$commit" "${work}/v1"
mkdir -p "$(dirname "$DEST")"
rm -rf "$DEST"
cp -R "${work}/v1" "$DEST"
echo "wrote ${DEST#"${ROOT}"/} from ${REPO}@${commit}"
