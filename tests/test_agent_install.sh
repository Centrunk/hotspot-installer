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
    assert_not_contains "$out" "$T_TOKEN2"
    assert_eq "$(cat /etc/centrunk-agent/token)" "$T_TOKEN2"
    assert_contains /usr/local/bin/centrunk-agent "v2"
    assert_eq "$(grep -c '^restart centrunk-agent.service$' "$T_SYSTEMCTL_LOG")" "2"
    assert_mode /etc/centrunk-agent/token 600 root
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
