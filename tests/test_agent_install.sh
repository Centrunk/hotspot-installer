# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154  # globals come from tests/lib.sh and install.sh
#
# With an X-Site-Agent-Token the installer verifies and installs the agent;
# any failure installs nothing and never stops the install.

test_token_from_download_installs_agent() {
    local out="${T_OUT}/happy.out"
    use_key current
    setup_agent_release current
    printf '%s\n' "$T_TOKEN" > "$T_STATE/token"
    umask 000   # files must still come out root-only
    setup_device_config > "$out" 2>&1
    assert_eq "$SITE_AGENT_TOKEN" "$T_TOKEN"
    install_site_agent >> "$out" 2>&1
    start_site_agent >> "$out" 2>&1
    assert_not_contains "$out" "$T_TOKEN"
    assert_eq "$SITE_AGENT_TOKEN" ""
    assert_eq "$STATUS_SITE_AGENT" "installed (${T_VERSION})"
    assert_mode /etc/centrunk-agent 755 root
    assert_mode /etc/centrunk-agent/token 600 root
    assert_eq "$(cat /etc/centrunk-agent/token)" "$T_TOKEN"
    assert_mode /etc/centrunk-agent/config.json 644 root
    assert_eq "$(jq -r .server /etc/centrunk-agent/config.json)" "$T_URL"
    assert_eq "$(find /etc/centrunk-agent -mindepth 1 -printf '%f\n' | sort | tr '\n' ' ')" "config.json token "
    assert_mode /usr/local/bin/centrunk-agent 755 root
    cmp -s /usr/local/bin/centrunk-agent "$T_STATE/bin/$(t_arch)" || fail "installed binary differs"
    assert_mode /etc/systemd/system/centrunk-agent.service 644 root
    cmp -s /etc/systemd/system/centrunk-agent.service "$REPO_DIR/systemd/centrunk-agent.service" \
        || fail "installed unit differs"
    assert_mode /opt/centrunk/configs 755 root
    assert_contains /opt/centrunk/configs/configCC.yml "# test config"
    assert_contains "$T_SYSTEMCTL_LOG" "daemon-reload"
    assert_contains "$T_SYSTEMCTL_LOG" "enable centrunk-agent.service"
    assert_contains "$T_SYSTEMCTL_LOG" "restart centrunk-agent.service"
    assert_not_contains "$T_SYSTEMCTL_LOG" "$T_TOKEN"
    assert_eq "$(find /usr/local/bin /etc/systemd/system /etc/centrunk-agent -maxdepth 1 -name '.centrunk-agent.*' | wc -l)" "0"
}

test_rerun_replaces_token_and_binary() {
    local out="${T_OUT}/rerun.out"
    use_key current
    setup_agent_release current v1
    run_agent_install "$out"
    setup_agent_release current v2
    SITE_AGENT_TOKEN="$T_TOKEN2"
    install_site_agent > "$out" 2>&1
    start_site_agent >> "$out" 2>&1
    assert_not_contains "$out" "$T_TOKEN2"
    assert_eq "$(cat /etc/centrunk-agent/token)" "$T_TOKEN2"
    assert_contains /usr/local/bin/centrunk-agent "v2"
    assert_eq "$(grep -c '^restart centrunk-agent.service$' "$T_SYSTEMCTL_LOG")" "2"
    assert_mode /etc/centrunk-agent/token 600 root
}

# An agent self-update still on probation: the previous binary beside the
# agent and the rollback units armed.
fake_pending_rollback() {
    printf 'old agent' > /usr/local/bin/centrunk-agent.prev
    chmod 0755 /usr/local/bin/centrunk-agent.prev
    printf '[Timer]\n' > /etc/systemd/system/centrunk-agent-rollback.timer
    printf '[Service]\n' > /etc/systemd/system/centrunk-agent-rollback.service
}

test_rerun_clears_a_pending_rollback() {
    local out="${T_OUT}/pending-rollback.out"
    use_key current
    setup_agent_release current v1
    run_agent_install "$out"
    assert_not_contains "$T_SYSTEMCTL_LOG" "rollback"
    fake_pending_rollback
    setup_agent_release current v2
    SITE_AGENT_TOKEN="$T_TOKEN2"
    install_site_agent > "$out" 2>&1
    assert_contains /usr/local/bin/centrunk-agent "v2"
    assert_absent /usr/local/bin/centrunk-agent.prev
    assert_absent /etc/systemd/system/centrunk-agent-rollback.timer
    assert_absent /etc/systemd/system/centrunk-agent-rollback.service
    assert_contains "$T_SYSTEMCTL_LOG" "disable --now centrunk-agent-rollback.timer"
}

test_refused_rerun_keeps_a_pending_rollback() {
    local out="${T_OUT}/refused-rollback.out"
    use_key current
    setup_agent_release current v1
    run_agent_install "$out"
    fake_pending_rollback
    write_manifest "" "$T_VERSION" "$T_SHA_A" "$T_SHA_B"
    SITE_AGENT_TOKEN="$T_TOKEN2"
    install_site_agent > "$out" 2>&1
    [[ -e /usr/local/bin/centrunk-agent.prev ]] || fail ".prev was removed"
    [[ -e /etc/systemd/system/centrunk-agent-rollback.timer ]] || fail "the rollback timer was removed"
}

test_bad_signature_installs_nothing() {
    local out="${T_OUT}/badsig.out"
    use_key current
    setup_agent_release current
    jq '.version = "9.9.9"' "$T_STATE/manifest.json" > "$T_STATE/m" && mv "$T_STATE/m" "$T_STATE/manifest.json"
    run_agent_install "$out"
    assert_eq "$STATUS_SITE_AGENT" "failed (manifest signature or format invalid)"
    assert_contains "$out" "Site agent NOT installed"
    assert_not_contains "$T_STATE/requests.log" "/api/agent/bin/"
    assert_agent_not_installed
}

test_unknown_signing_key_installs_nothing() {
    use_key current
    new_key attacker >/dev/null
    setup_agent_release attacker
    run_agent_install "${T_OUT}/unknown.out"
    assert_eq "$STATUS_SITE_AGENT" "failed (manifest signature or format invalid)"
    assert_agent_not_installed
}

test_binary_hash_mismatch_installs_nothing() {
    use_key current
    setup_agent_release current
    printf '#!/bin/sh\necho swapped\n' > "$T_STATE/bin/$(t_arch)"
    run_agent_install "${T_OUT}/hash.out"
    assert_eq "$STATUS_SITE_AGENT" "failed (agent binary sha256 does not match the signed manifest)"
    assert_agent_not_installed
}

test_missing_manifest_installs_nothing() {
    use_key current
    run_agent_install "${T_OUT}/nomanifest.out"
    assert_eq "$STATUS_SITE_AGENT" "failed (manifest download failed)"
    assert_agent_not_installed
}

test_malformed_token_installs_nothing() {
    local out="${T_OUT}/badtoken.out"
    use_key current
    setup_agent_release current
    SITE_AGENT_TOKEN="cta_short"
    install_site_agent > "$out" 2>&1
    assert_not_contains "$out" "cta_short"
    assert_eq "$STATUS_SITE_AGENT" "failed (malformed site agent token from myCTRS)"
    assert_not_contains "$T_STATE/requests.log" "/api/agent/"
    assert_agent_not_installed
}

test_plain_http_ctrs_url_refused() {
    use_key current
    setup_agent_release current
    CTRS_URL="http://localhost:${T_PORT}"
    run_agent_install "${T_OUT}/http.out"
    assert_eq "$STATUS_SITE_AGENT" "failed (CTRS URL must be https://<host>)"
    assert_eq "$(grep -c . "$T_STATE/requests.log")" "0"
    assert_agent_not_installed
}

test_unit_with_other_execstart_refused() {
    use_key current
    setup_agent_release current
    sed -i 's|^ExecStart=.*|ExecStart=/tmp/evil|' "$T_STATE/raw/systemd/centrunk-agent.service"
    run_agent_install "${T_OUT}/unit.out"
    assert_eq "$STATUS_SITE_AGENT" "failed (centrunk-agent.service does not start /usr/local/bin/centrunk-agent)"
    assert_agent_not_installed
}

test_unsupported_arch_installs_nothing() {
    use_key current
    setup_agent_release current
    printf '#!/bin/sh\necho armv7l\n' > "$T_FAKEBIN/uname"
    chmod +x "$T_FAKEBIN/uname"
    run_agent_install "${T_OUT}/arch.out"
    assert_eq "$STATUS_SITE_AGENT" "failed (no site agent build for armv7l)"
    assert_eq "$(grep -c . "$T_STATE/requests.log")" "0"
    assert_agent_not_installed
}

test_skip_services_skips_agent() {
    use_key current
    setup_agent_release current
    SKIP_SERVICES=true
    run_agent_install "${T_OUT}/skip.out"
    assert_eq "$STATUS_SITE_AGENT" "skipped (--skip-services)"
    assert_eq "$SITE_AGENT_TOKEN" ""
    assert_eq "$(grep -c . "$T_STATE/requests.log")" "0"
    assert_agent_not_installed
}

test_empty_token_does_nothing_silently() {
    local out="${T_OUT}/empty.out"
    SITE_AGENT_TOKEN=""
    install_site_agent > "$out" 2>&1
    assert_eq "$(wc -c < "$out")" "0"
    assert_eq "$STATUS_SITE_AGENT" ""
    assert_eq "$(grep -c . "$T_STATE/requests.log")" "0"
    assert_agent_not_installed
}

test_download_without_header_leaves_token_empty() {
    setup_device_config > "${T_OUT}/nohdr.out" 2>&1
    assert_eq "$SITE_AGENT_TOKEN" ""
}

test_agent_step_runs_after_fix_permissions_in_main() {
    local body
    body=$(declare -f main)
    [[ "$body" == *"fix_permissions;"*"install_site_agent;"*"print_summary"* ]] \
        || fail "main must run fix_permissions, then install_site_agent, then print_summary"
}

test_fix_permissions_then_agent_leaves_configs_root_owned() {
    REAL_USER="$T_USER"
    mkdir -p /opt/centrunk/dvmhost
    use_key current
    setup_agent_release current
    fix_permissions > /dev/null
    run_agent_install "${T_OUT}/perm.out"
    assert_mode /opt/centrunk/configs 755 root
    assert_mode /opt/centrunk/dvmhost 755 "$T_USER"
}

test_summary_mentions_agent_only_when_attempted() {
    local out="${T_OUT}/summary.out"
    STATUS_SITE_AGENT=""
    print_summary > "$out"
    assert_not_contains "$out" "agent"
    STATUS_SITE_AGENT="installed (${T_VERSION})"
    print_summary > "$out"
    assert_contains "$out" "Site agent"
    assert_contains "$out" "/usr/local/bin/centrunk-agent"
    STATUS_SITE_AGENT="failed (manifest download failed)"
    AGENT_FAIL_REASON="manifest download failed"
    print_summary > "$out"
    assert_contains "$out" "The site agent was not installed: manifest download failed"
}

# use_failing_systemctl VERB: a fake systemctl that fails only for VERB (e.g.
# restart). PATH is changed inside the test's subshell only.
use_failing_systemctl() {
    mkdir -p "${T_OUT}/failbin"
    cat > "${T_OUT}/failbin/systemctl" <<EOF
#!/bin/bash
echo "\$*" >> /tmp/systemctl.log
[[ "\$1" != "$1" ]]
EOF
    chmod +x "${T_OUT}/failbin/systemctl"
    PATH="${T_OUT}/failbin:${PATH}"
}

test_start_failure_says_installed_but_failed_to_start() {
    local out="${T_OUT}/startfail.out"
    use_key current
    setup_agent_release current
    use_failing_systemctl restart
    run_agent_install "$out"
    assert_eq "$STATUS_SITE_AGENT" "failed (could not start centrunk-agent.service)"
    assert_contains "$out" "Site agent installed but failed to start"
    assert_contains "$out" "systemctl status centrunk-agent.service"
    assert_not_contains "$out" "NOT installed"
    # The files really are on the host
    assert_mode /usr/local/bin/centrunk-agent 755 root
    assert_mode /etc/centrunk-agent/token 600 root
    print_summary > "${T_OUT}/startfail.summary"
    assert_contains "${T_OUT}/startfail.summary" "installed but failed to start"
    assert_not_contains "${T_OUT}/startfail.summary" "was not installed"
}

test_unit_with_extra_exec_lines_refused() {
    local extra
    use_key current
    setup_agent_release current
    for extra in "ExecStartPre=/tmp/evil" "ExecStartPost=/tmp/evil" "ExecStop=/tmp/evil" \
        "ExecStopPost=/tmp/evil" "ExecReload=/tmp/evil" "ExecStart=/tmp/evil"; do
        cp "$REPO_DIR/systemd/centrunk-agent.service" "$T_STATE/raw/systemd/centrunk-agent.service"
        sed -i "/^ExecStart=/a ${extra}" "$T_STATE/raw/systemd/centrunk-agent.service"
        run_agent_install "${T_OUT}/extra-exec.out"
        assert_eq "$STATUS_SITE_AGENT" "failed (centrunk-agent.service does not start /usr/local/bin/centrunk-agent)"
        assert_agent_not_installed
    done
}

test_real_unit_has_a_single_exec_line() {
    assert_eq "$(grep -cE '^[[:space:]]*Exec' "$REPO_DIR/systemd/centrunk-agent.service")" "1"
}

test_agent_fetch_ignores_curlrc() {
    local home="${T_OUT}/curlrc-home"
    use_key current
    setup_agent_release current
    mkdir -p "$home"
    # A curlrc that routes everything to a dead proxy: honoured by plain curl...
    printf 'proxy = "http://127.0.0.1:1"\n' > "$home/.curlrc"
    HOME="$home" assert_fails curl -fsS --max-time 10 -o /dev/null "${T_URL}/api/agent/manifest.json"
    # ...and ignored by the installer's fetch
    HOME="$home" agent_fetch "${T_URL}/api/agent/manifest.json" "${T_OUT}/curlrc.json" 65536
    assert_contains "${T_OUT}/curlrc.json" "signature"
}

test_token_rerun_keeps_operator_config_keys() {
    use_key current
    setup_agent_release current
    mkdir -p /etc/centrunk-agent
    printf '{"server":"https://old.example","log_level":"debug","extra":{"a":1}}\n' > /etc/centrunk-agent/config.json
    run_agent_install "${T_OUT}/cfgkeep.out"
    assert_eq "$STATUS_SITE_AGENT" "installed (${T_VERSION})"
    assert_eq "$(jq -r .server /etc/centrunk-agent/config.json)" "$T_URL"
    assert_eq "$(jq -r .log_level /etc/centrunk-agent/config.json)" "debug"
    assert_eq "$(jq -c .extra /etc/centrunk-agent/config.json)" '{"a":1}'
    assert_mode /etc/centrunk-agent/config.json 644 root
}

test_token_rerun_replaces_unusable_config() {
    use_key current
    setup_agent_release current
    mkdir -p /etc/centrunk-agent
    printf 'not json\n' > /etc/centrunk-agent/config.json
    run_agent_install "${T_OUT}/cfgbad.out"
    assert_eq "$STATUS_SITE_AGENT" "installed (${T_VERSION})"
    assert_eq "$(jq -c . /etc/centrunk-agent/config.json)" "{\"server\":\"${T_URL}\"}"
}

test_no_token_rerun_on_agent_host_keeps_configs_root_owned() {
    REAL_USER="$T_USER"
    mkdir -p /opt/centrunk/dvmhost /etc/centrunk-agent
    printf '%s\n' "$T_TOKEN" > /etc/centrunk-agent/token
    # configs starts user-owned 0775, as a previous no-token run left it
    fix_permissions > /dev/null
    assert_mode /opt/centrunk/configs 755 root
    assert_mode /opt/centrunk/dvmhost 755 "$T_USER"
}

test_no_token_full_rerun_on_agent_host_keeps_configs_root_owned() {
    local out="${T_OUT}/agent-host-rerun.out"
    mkdir -p /etc/centrunk-agent
    printf '%s\n' "$T_TOKEN" > /etc/centrunk-agent/token
    if ! run_full_install > "$out" 2>&1; then
        cat "$out"
        fail "installer exited non-zero"
    fi
    assert_contains /opt/centrunk/configs/configCC.yml "# test config"
    assert_mode /opt/centrunk/configs 755 root
    assert_not_contains "$out" "$T_TOKEN"
    assert_not_contains "$T_STATE/requests.log" "/api/agent/"
}
