#!/bin/bash
#
# Run the site-agent tests in throwaway Debian containers (bookworm and
# trixie: OpenSSL 3.0 and 3.5). Never run tests/run.sh on your own machine.
#
set -e

cd "$(dirname "${BASH_SOURCE[0]}")/.."

if command -v podman >/dev/null 2>&1; then
    RUNTIME="podman"
elif command -v docker >/dev/null 2>&1; then
    RUNTIME="docker"
else
    echo "Docker or Podman is required" >&2
    exit 1
fi

for release in bookworm trixie; do
    echo "=== debian:${release}-slim ==="
    "$RUNTIME" run --rm -v "${PWD}:/src:ro" "docker.io/library/debian:${release}-slim" bash -c '
        set -e
        apt-get update -qq
        apt-get install -y -qq --no-install-recommends \
            curl jq openssl ca-certificates python3 unzip xz-utils >/dev/null
        cp -r /src /work
        bash /work/tests/run.sh'
done
