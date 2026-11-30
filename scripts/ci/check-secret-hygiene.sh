#!/usr/bin/env bash
# Prevent local environment files from being added to version control.
# Secret content is inspected separately by Gitleaks; this guard makes the
# repository boundary explicit and catches accidental `git add -f` usage.
set -Eeuo pipefail

failed=0

# Compose templates (config/compose.*.env.example) are the only tracked env files. They must
# hold placeholders: every password, secret, key or token value is empty or starts with
# "change-me" or "<".
is_compose_template() {
  [[ "$1" == config/compose.*.env.example && "$1" != */*/* ]]
}

while IFS= read -r -d '' path; do
  if is_compose_template "$path"; then
    while IFS= read -r line; do
      name="${line%%=*}"
      value="${line#*=}"
      if [[ -n "$value" && "$value" != change-me* && "$value" != '<'* ]]; then
        printf 'error: %s sets %s to a non-placeholder value\n' "$path" "$name" >&2
        failed=1
      fi
    done < <(grep -E '^[A-Z0-9_]*(PASSWORD|SECRET|TOKEN|ACCESS_KEY|SECRET_KEY|KMS_KEY_ID)[A-Z0-9_]*=' "$path" || true)
    continue
  fi
  printf 'error: environment file must not be tracked: %s\n' "$path" >&2
  failed=1
done < <(git ls-files -z -- .env '.env.*' '*.env' '*.env.*')

# Verify that the ignore policy covers both repository-root and config paths.
for path in .env .env.local .env.live-demo config/dcg-local.env config/dcg-local.env.example config/compose.live-demo.env; do
  if ! git check-ignore --quiet --no-index -- "$path"; then
    printf 'error: expected environment file to be ignored: %s\n' "$path" >&2
    failed=1
  fi
done

if (( failed )); then
  printf '%s\n' 'Keep credentials in your secret manager or untracked local environment files.' >&2
  exit 1
fi

printf '%s\n' 'Secret-hygiene path policy passed.'
