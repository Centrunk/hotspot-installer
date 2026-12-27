# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154  # globals come from tests/lib.sh and install.sh
#
# tests/check-agent-sync.sh against a fake myctrs checkout.

fake_myctrs() {
    local d=/tmp/fake-myctrs
    rm -rf "$d"
    mkdir -p "$d/agent/internal/manifest" "$d/agent/systemd"
    printf '%s\n' "$AGENT_MANIFEST_PUBKEY" > "$d/agent/internal/manifest/pubkey.txt"
    printf '%s' "$AGENT_MANIFEST_PUBKEY2" > "$d/agent/internal/manifest/pubkey2.txt"
    printf '%s\n' "$AGENT_MANIFEST_PUBKEY_BACKUP" > "$d/agent/internal/manifest/pubkey_backup.txt"
    cp "$REPO_DIR/systemd/centrunk-agent.service" "$d/agent/systemd/"
    echo "$d"
}

test_sync_check_passes_when_identical() {
    local d
    d=$(fake_myctrs)
    bash "$REPO_DIR/tests/check-agent-sync.sh" "$d" > "${T_OUT}/sync.out" 2>&1 || { cat "${T_OUT}/sync.out"; fail "sync check failed"; }
}

test_sync_check_fails_on_key_or_unit_drift() {
    local d
    d=$(fake_myctrs)
    new_key rotated > "$d/agent/internal/manifest/pubkey2.txt"
    assert_fails bash "$REPO_DIR/tests/check-agent-sync.sh" "$d"
    d=$(fake_myctrs)
    echo "# drift" >> "$d/agent/systemd/centrunk-agent.service"
    assert_fails bash "$REPO_DIR/tests/check-agent-sync.sh" "$d"
}

test_sync_check_fails_on_backup_key_drift() {
    local d
    d=$(fake_myctrs)
    new_key rotated > "$d/agent/internal/manifest/pubkey_backup.txt"
    assert_fails bash "$REPO_DIR/tests/check-agent-sync.sh" "$d"
}

test_sync_check_fails_on_primary_key_drift_or_empty() {
    local d
    d=$(fake_myctrs)
    new_key rotated > "$d/agent/internal/manifest/pubkey.txt"
    assert_fails bash "$REPO_DIR/tests/check-agent-sync.sh" "$d"
    d=$(fake_myctrs)
    : > "$d/agent/internal/manifest/pubkey.txt"
    assert_fails bash "$REPO_DIR/tests/check-agent-sync.sh" "$d"
}
