# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154  # globals come from tests/lib.sh and install.sh
#
# NetBird can change the host's DNS, so it joins after every download, and
# the services start last, once the VPN is up.

test_main_joins_netbird_after_downloads_and_starts_services_last() {
    local body
    body=$(declare -f main)
    [[ "$body" == *"install_services;"*"fix_permissions;"*"install_site_agent;"*"connect_netbird;"*"start_services;"*"start_site_agent;"*"print_summary"* ]] \
        || fail "main must finish the downloads, then join NetBird, then start the services"
}

test_install_services_enables_and_start_services_starts() {
    printf '# test config\n' > /opt/centrunk/configs/configCC.yml
    printf '# test config\n' > /opt/centrunk/configs/configVC2.yml
    install_services > "${T_OUT}/services.out" 2>&1
    assert_eq "$STATUS_SERVICES" "installed (2 services)"
    assert_contains "$T_SYSTEMCTL_LOG" "enable centrunk.cc.service"
    assert_contains "$T_SYSTEMCTL_LOG" "enable centrunk.vc2.service"
    assert_not_contains "$T_SYSTEMCTL_LOG" "--now"
    assert_eq "$(grep -c '^start ' "$T_SYSTEMCTL_LOG" || true)" "0"
    start_services > "${T_OUT}/services-start.out" 2>&1
    assert_eq "$(grep '^start ' "$T_SYSTEMCTL_LOG" | sort | tr '\n' ' ')" \
        "start centrunk.cc.service start centrunk.vc2.service "
}

test_start_services_does_nothing_when_none_were_installed() {
    SKIP_SERVICES=true
    printf '# test config\n' > /opt/centrunk/configs/configCC.yml
    install_services > /dev/null 2>&1
    start_services > "${T_OUT}/services-skip.out" 2>&1
    assert_eq "$(wc -c < "${T_OUT}/services-skip.out")" "0"
    assert_eq "$(grep -c . "$T_SYSTEMCTL_LOG" || true)" "0"
}

test_service_start_failure_warns_and_continues() {
    local out="${T_OUT}/services-fail.out"
    printf '# test config\n' > /opt/centrunk/configs/configCC.yml
    install_services > /dev/null 2>&1
    use_failing_systemctl start
    start_services > "$out" 2>&1
    assert_contains "$out" "Could not start centrunk.cc.service"
}

test_agent_starts_only_in_start_site_agent() {
    use_key current
    setup_agent_release current
    SITE_AGENT_TOKEN="$T_TOKEN"
    install_site_agent > "${T_OUT}/agent-start.out" 2>&1
    assert_contains "$T_SYSTEMCTL_LOG" "enable centrunk-agent.service"
    assert_not_contains "$T_SYSTEMCTL_LOG" "restart centrunk-agent.service"
    start_site_agent >> "${T_OUT}/agent-start.out" 2>&1
    assert_contains "$T_SYSTEMCTL_LOG" "restart centrunk-agent.service"
}
