#!/usr/bin/env bash
# Check that every external base/runtime image publishes linux/amd64 AND linux/arm64.
#
# Sources scanned (relative to the repository root):
#   - every FROM line in docker/*.Dockerfile
#   - every `image:` key in docker-compose*.yml
# Skipped: local build tags (dcg/*, *:local), build-stage aliases, `scratch`.
#
# Exit 0 when every image has both platforms, 1 otherwise (including lookup errors).
# Requires: docker (with `docker manifest inspect`) and jq.
set -Eeuo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$root"

required=(linux/amd64 linux/arm64)

for tool in docker jq; do
  command -v "$tool" >/dev/null 2>&1 || { echo "error: $tool is required" >&2; exit 1; }
done

# Resolve ${VAR:-default} / ${VAR-default} to the default; plain ${VAR} is left unresolved.
resolve_defaults() { sed -E 's/\$\{[A-Za-z_][A-Za-z0-9_]*:?-([^}]*)\}/\1/g'; }

is_local() {
  case "$1" in
    dcg/*|*:local|scratch) return 0 ;;
    *) return 1 ;;
  esac
}

declare -a images=() sources=()
add_image() {
  local image=$1 source=$2 i
  for i in "${!images[@]}"; do
    if [[ "${images[$i]}" == "$image" ]]; then
      sources[$i]="${sources[$i]}, $source"
      return
    fi
  done
  images+=("$image")
  sources+=("$source")
}

skipped=()

shopt -s nullglob
for file in docker/*.Dockerfile; do
  stages=()
  while IFS= read -r line; do
    # FROM [--platform=...] image [AS name]
    read -r -a words <<<"$line"
    image=""
    alias=""
    for ((i = 1; i < ${#words[@]}; i++)); do
      w=${words[$i]}
      if [[ "$w" == --* ]]; then continue; fi
      if [[ -z "$image" ]]; then image=$w; continue; fi
      if [[ "$(printf %s "$w" | tr "[:upper:]" "[:lower:]")" == "as" && $((i + 1)) -lt ${#words[@]} ]]; then alias=${words[$((i + 1))]}; fi
      break
    done
    [[ -n "$image" ]] || continue
    stage_ref=0
    for s in "${stages[@]+"${stages[@]}"}"; do [[ "$s" == "$image" ]] && stage_ref=1; done
    [[ -n "$alias" ]] && stages+=("$alias")
    if ((stage_ref)) || is_local "$image"; then
      skipped+=("$image ($file)")
      continue
    fi
    if [[ "$image" == *'$'* ]]; then
      echo "error: unresolved build ARG in FROM: $image ($file)" >&2
      exit 1
    fi
    add_image "$image" "$file"
  done < <(grep -iE '^[[:space:]]*FROM[[:space:]]' "$file")
done

for file in docker-compose*.yml; do
  while IFS= read -r image; do
    image=$(printf '%s' "$image" | resolve_defaults)
    if is_local "$image"; then
      skipped+=("$image ($file)")
      continue
    fi
    add_image "$image" "$file"
  done < <(sed -nE 's/^[[:space:]]*image:[[:space:]]*["'\'']?([^"'\''#[:space:]]+)["'\'']?.*$/\1/p' "$file")
done

if ((${#images[@]} == 0)); then
  echo "error: no images found to check" >&2
  exit 1
fi

# Print the platforms (os/arch[/variant]) that a reference publishes, one per line.
platforms_of() {
  local ref=$1 json
  json=$(docker manifest inspect "$ref" 2>/dev/null) || return 1
  if jq -e '.manifests' >/dev/null 2>&1 <<<"$json"; then
    jq -r '.manifests[]
           | select(.platform.os != "unknown")
           | "\(.platform.os)/\(.platform.architecture)\(if .platform.variant then "/" + .platform.variant else "" end)"' <<<"$json"
  else
    # Single-platform image: ask for the verbose descriptor to learn its platform.
    docker manifest inspect --verbose "$ref" 2>/dev/null |
      jq -r '(if type == "array" then .[] else . end)
             | .Descriptor.platform | select(.)
             | "\(.os)/\(.architecture)\(if .variant then "/" + .variant else "" end)"'
  fi
}

has_platform() {
  # linux/arm64 also matches linux/arm64/v8.
  grep -qE "^$2(/|\$)" <<<"$1"
}

status=0
fmt='%-42s %-7s %-7s %-6s %s\n'
printf "$fmt" IMAGE AMD64 ARM64 RESULT SOURCE
printf "$fmt" "$(printf '%.0s-' {1..42})" ------- ------- ------ ------
for i in "${!images[@]}"; do
  image=${images[$i]}
  if ! plats=$(platforms_of "$image") || [[ -z "$plats" ]]; then
    printf "$fmt" "$image" "?" "?" ERROR "${sources[$i]}"
    status=1
    continue
  fi
  cols=()
  ok=1
  for p in "${required[@]}"; do
    if has_platform "$plats" "$p"; then cols+=(yes); else cols+=(NO); ok=0; fi
  done
  if ((ok)); then result=OK; else result=FAIL; status=1; fi
  printf "$fmt" "$image" "${cols[0]}" "${cols[1]}" "$result" "${sources[$i]}"
done

if ((${#skipped[@]})); then
  echo
  echo "Skipped (local build tags or build stages):"
  printf '  - %s\n' "${skipped[@]}"
fi

echo
if ((status == 0)); then
  echo "PASS: all ${#images[@]} images publish ${required[*]}"
else
  echo "FAIL: at least one image is missing ${required[*]} or could not be inspected"
fi
exit "$status"
