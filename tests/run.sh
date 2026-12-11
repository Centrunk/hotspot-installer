#!/bin/bash
#
# Site-agent installer tests. Root only, inside a throwaway container only:
# the tests write /etc, /usr/local/bin and /opt. Locally use
# tests/run-in-container.sh; CI runs this inside debian containers.
#
TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$TESTS_DIR")"

if [[ ! -f /.dockerenv && ! -f /run/.containerenv ]]; then
    echo "Refusing to run outside a container: use tests/run-in-container.sh" >&2
    exit 2
fi
if [[ $EUID -ne 0 ]]; then
    echo "tests/run.sh must run as root (inside the container)" >&2
    exit 2
fi

# shellcheck source=tests/lib.sh
source "$TESTS_DIR/lib.sh"
for test_file in "$TESTS_DIR"/test_*.sh; do
    # shellcheck disable=SC1090
    source "$test_file"
done

setup_suite || exit 1

total=0
failed=0
for fn in $(declare -F | awk '{print $3}' | grep '^test_' | sort); do
    total=$((total + 1))
    reset_host
    # A subshell per test: installer globals start fresh and set -e (from
    # install.sh) stops the test at its first failing assertion. Not inside an
    # `if`, which would switch set -e off.
    ( load_installer; "$fn" ) > "${T_OUT}/${fn}.log" 2>&1
    rc=$?
    if [[ $rc -eq 0 ]]; then
        echo "PASS ${fn}"
    else
        echo "FAIL ${fn}"
        sed 's/^/    /' "${T_OUT}/${fn}.log"
        failed=$((failed + 1))
    fi
done

teardown_suite
echo "$((total - failed))/${total} passed"
[[ $failed -eq 0 ]]
