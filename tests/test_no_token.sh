# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154  # globals come from tests/lib.sh and install.sh
#
# Without an X-Site-Agent-Token the installer behaves exactly as before the
# site agent: no agent files, directories, units, downloads or output.

assert_no_agent_artifacts() {
    assert_absent /etc/centrunk-agent
    assert_absent /var/lib/centrunk-agent
    assert_absent /usr/local/bin/centrunk-agent
    assert_absent /etc/systemd/system/centrunk-agent.service
    assert_eq "$(find /usr/local/bin /etc/systemd/system -maxdepth 1 -name '.centrunk-agent.*' | wc -l)" "0"
    assert_not_contains "$T_SYSTEMCTL_LOG" "centrunk-agent"
    assert_not_contains "$T_STATE/requests.log" "/api/agent/"
    assert_not_contains "$T_STATE/requests.log" "centrunk-agent"
}

test_no_token_full_install_leaves_no_agent_trace() {
    local out="${T_OUT}/full-no-token.out"
    if ! run_full_install > "$out" 2>&1; then
        cat "$out"
        fail "installer exited non-zero"
    fi
    assert_contains "$out" "Installation Complete!"
    assert_contains /opt/centrunk/configs/configCC.yml "# test config"
    assert_no_agent_artifacts
    # Exactly today's three device API calls, nothing else
    assert_eq "$(grep -c . "$T_STATE/requests.log")" "3"
    assert_contains "$T_STATE/requests.log" "POST /api/device/register/"
    assert_contains "$T_STATE/requests.log" "GET /api/device/poll/TEST-CODE/"
    assert_contains "$T_STATE/requests.log" "GET /api/device/download/TEST-CODE/"
    assert_not_contains "$out" "agent"
    # fix_permissions still hands /opt/centrunk, configs included, to the sudo user
    assert_mode /opt/centrunk/configs 775 "$T_USER"
}

test_main_runs_when_executed_or_piped() {
    local out="${T_OUT}/main-guard.out" copy=/tmp/install-guard.sh
    cp "$REPO_DIR/install.sh" "$copy"
    chmod 0644 "$copy"
    # As nobody, main's first step (check_root) refuses: proof that main ran.
    setpriv --reuid=65534 --regid=65534 --clear-groups bash "$copy" > "$out" 2>&1 \
        && fail "executed install.sh should exit 1 for a non-root user"
    assert_contains "$out" "must be run as root"
    setpriv --reuid=65534 --regid=65534 --clear-groups bash < "$copy" > "$out" 2>&1 \
        && fail "piped install.sh should exit 1 for a non-root user"
    assert_contains "$out" "must be run as root"
}
