#!/bin/sh
# Writes a Maven settings.xml that mirrors `central` to the given URL.
#   write-maven-settings.sh <mirror-url> <output-file>
# An empty <mirror-url> writes a settings file with no mirror, so Maven uses Maven Central directly.
# The file holds no credentials. Used by docker/*.Dockerfile and the Maven steps in
# .github/workflows/*.yml (default mirror: Google's Maven Central mirror), to avoid the HTTP 429s
# that repo.maven.apache.org returns to busy shared runners.
set -eu

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <mirror-url|''> <output-file>" >&2
  exit 2
fi

mirror_url=$1
output=$2
mkdir -p "$(dirname "$output")"

if [ -z "$mirror_url" ]; then
  cat >"$output" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<settings xmlns="http://maven.apache.org/SETTINGS/1.2.0"
          xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
          xsi:schemaLocation="http://maven.apache.org/SETTINGS/1.2.0 https://maven.apache.org/xsd/settings-1.2.0.xsd">
</settings>
EOF
  echo "Maven settings: no mirror, resolving from Maven Central directly ($output)"
  exit 0
fi

case "$mirror_url" in
  https://*) ;;
  *)
    echo "MAVEN_MIRROR_URL must be an https:// URL, got: $mirror_url" >&2
    exit 2
    ;;
esac

cat >"$output" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<settings xmlns="http://maven.apache.org/SETTINGS/1.2.0"
          xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
          xsi:schemaLocation="http://maven.apache.org/SETTINGS/1.2.0 https://maven.apache.org/xsd/settings-1.2.0.xsd">
  <mirrors>
    <mirror>
      <id>central-mirror</id>
      <name>Maven Central mirror</name>
      <mirrorOf>central</mirrorOf>
      <url>${mirror_url}</url>
    </mirror>
  </mirrors>
</settings>
EOF
echo "Maven settings: central mirrored to ${mirror_url} ($output)"
