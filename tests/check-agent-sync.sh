#!/bin/bash
#
# install.sh embeds the site agent's manifest public keys and this repo serves
# systemd/centrunk-agent.service; both must match the agent in Centrunk/myctrs.
# Run after every myctrs agent key rotation or unit change:
#   tests/check-agent-sync.sh /path/to/myctrs
#
set -e

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AGENT_DIR="${1:?usage: tests/check-agent-sync.sh /path/to/myctrs}/agent"

embedded() {
    sed -n -E "s/^${1}=\"([^\"]*)\"$/\1/p" "${REPO_DIR}/install.sh"
}

status=0
want=$(tr -d '[:space:]' < "${AGENT_DIR}/internal/manifest/pubkey.txt")
if [[ -z "$want" || -z "$(embedded AGENT_MANIFEST_PUBKEY)" ]]; then
    echo "AGENT_MANIFEST_PUBKEY or agent/internal/manifest/pubkey.txt is empty or missing"
    status=1
elif [[ "$(embedded AGENT_MANIFEST_PUBKEY)" != "$want" ]]; then
    echo "AGENT_MANIFEST_PUBKEY differs from agent/internal/manifest/pubkey.txt"
    status=1
fi
want=$(tr -d '[:space:]' < "${AGENT_DIR}/internal/manifest/pubkey2.txt")
if [[ "$(embedded AGENT_MANIFEST_PUBKEY2)" != "$want" ]]; then
    echo "AGENT_MANIFEST_PUBKEY2 differs from agent/internal/manifest/pubkey2.txt"
    status=1
fi
want=$(tr -d '[:space:]' < "${AGENT_DIR}/internal/manifest/pubkey_backup.txt")
if [[ "$(embedded AGENT_MANIFEST_PUBKEY_BACKUP)" != "$want" ]]; then
    echo "AGENT_MANIFEST_PUBKEY_BACKUP differs from agent/internal/manifest/pubkey_backup.txt"
    status=1
fi
if ! cmp -s "${REPO_DIR}/systemd/centrunk-agent.service" "${AGENT_DIR}/systemd/centrunk-agent.service"; then
    echo "systemd/centrunk-agent.service differs from agent/systemd/centrunk-agent.service"
    status=1
fi
if [[ $status -eq 0 ]]; then
    echo "In sync with ${AGENT_DIR}"
fi
exit "$status"
