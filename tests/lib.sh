# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154  # globals are shared between lib.sh, install.sh and the test_*.sh files
#
# Helpers for the installer's site-agent tests. Sourced by tests/run.sh, which
# runs only as root inside a throwaway Debian container: these tests write
# /etc, /usr/local/bin and /opt. TESTS_DIR and REPO_DIR come from tests/run.sh.

T_STATE=/tmp/fake-ctrs                  # fake myCTRS state (tests/fake_ctrs.py)
T_PORT=8443
T_URL="https://localhost:${T_PORT}"
T_FAKEBIN=/tmp/fakebin                  # fake systemctl, apt-get, git, wget
T_SYSTEMCTL_LOG=/tmp/systemctl.log
T_OUT=/tmp/test-out                     # one log per test
T_KEYS=/tmp/test-keys
T_USER=ctrstest                         # stands in for the sudo user (uid 1000)
T_TOKEN="cta_AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-AbCdE"
T_SERVER_PID=""

fail() {
    echo "ASSERTION FAILED: $*"
    return 1
}

assert_eq() {
    [[ "$1" == "$2" ]] || fail "expected [$2], got [$1]"
}

assert_absent() {
    [[ ! -e "$1" && ! -L "$1" ]] || fail "$1 exists"
}

assert_contains() {
    grep -qF -- "$2" "$1" || fail "$1 does not contain [$2]"
}

# Case-insensitive: "agent" must not appear in any spelling.
assert_not_contains() {
    ! grep -qiF -- "$2" "$1" || fail "$1 contains [$2]"
}

# assert_mode PATH OCTAL OWNER, e.g. assert_mode /etc/centrunk-agent/token 600 root
assert_mode() {
    local got
    got=$(stat -c '%a %U' "$1" 2>/dev/null) || { fail "$1 is missing"; return 1; }
    assert_eq "$got" "$2 $3"
}

# assert_fails CMD...: CMD must exit non-zero.
assert_fails() {
    if "$@"; then
        fail "expected failure: $*"
    fi
}

make_tls_cert() {
    local d="$T_STATE"
    openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=fake-ctrs test CA" \
        -keyout "$d/ca.key" -out "$d/ca.pem" 2>/dev/null
    openssl req -newkey rsa:2048 -nodes -subj "/CN=localhost" \
        -keyout "$d/key.pem" -out "$d/leaf.csr" 2>/dev/null
    printf 'subjectAltName=DNS:localhost,IP:127.0.0.1\nbasicConstraints=CA:FALSE\n' > "$d/leaf.ext"
    openssl x509 -req -in "$d/leaf.csr" -CA "$d/ca.pem" -CAkey "$d/ca.key" -CAcreateserial \
        -days 2 -extfile "$d/leaf.ext" -out "$d/cert.pem" 2>/dev/null
    # Trusted through the system store, so the installer's curl verifies as usual (no -k)
    cp "$d/ca.pem" /usr/local/share/ca-certificates/fake-ctrs-ca.crt
    update-ca-certificates >/dev/null 2>&1
}

make_fakes() {
    mkdir -p "$T_FAKEBIN"
    cat > "$T_FAKEBIN/systemctl" <<'EOF'
#!/bin/bash
echo "$*" >> /tmp/systemctl.log
# remove_osquery treats a listed unit file as "osquery present"
[[ "$1" != "list-unit-files" ]]
EOF
    cat > "$T_FAKEBIN/apt-get" <<'EOF'
#!/bin/bash
echo "apt-get $*" >> /tmp/apt.log
EOF
    cat > "$T_FAKEBIN/git" <<'EOF'
#!/bin/bash
# clone_firmware: "git clone ... <dest>" makes the directory; "git -C" pulls
if [[ "$1" == "clone" ]]; then
    mkdir -p "${!#}"
elif [[ "$1" == "-C" ]]; then
    echo "Already up to date."
fi
EOF
    cat > "$T_FAKEBIN/wget" <<'EOF'
#!/bin/bash
# install_dvmhost: writes a dvmhost tarball holding a stub binary
out=""
while [[ $# -gt 0 ]]; do
    if [[ "$1" == "-O" ]]; then out="$2"; shift 2; else shift; fi
done
d=$(mktemp -d)
printf '#!/bin/sh\necho fake dvmhost\n' > "$d/dvmhost"
chmod +x "$d/dvmhost"
tar -cJf "$out" -C "$d" dvmhost
rm -rf "$d"
EOF
    chmod +x "$T_FAKEBIN"/*
}

make_config_zip() {
    python3 - "$T_STATE/config.zip" <<'EOF'
import sys
import zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("configCC.yml", "# test config\n")
EOF
}

setup_suite() {
    mkdir -p "$T_STATE" "$T_FAKEBIN" "$T_OUT" "$T_KEYS"
    id -u "$T_USER" >/dev/null 2>&1 || useradd -M -u 1000 "$T_USER"
    make_tls_cert
    make_fakes
    make_config_zip
    python3 "$TESTS_DIR/fake_ctrs.py" "$T_STATE" "$T_PORT" >/dev/null 2>&1 &
    T_SERVER_PID=$!
    local _
    for _ in $(seq 1 50); do
        if curl -fsS -o /dev/null "${T_URL}/raw/" 2>/dev/null || [[ -s "$T_STATE/requests.log" ]]; then
            return 0
        fi
        sleep 0.1
    done
    echo "fake myCTRS did not start"
    return 1
}

teardown_suite() {
    [[ -n "$T_SERVER_PID" ]] && kill "$T_SERVER_PID" 2>/dev/null
    return 0
}

# A clean host before every test: no agent, an empty configs dir owned by the
# sudo user with mode 0775 (as fix_permissions leaves it today).
reset_host() {
    rm -rf /etc/centrunk-agent /var/lib/centrunk-agent /usr/local/bin/centrunk-agent \
        /usr/local/bin/centrunk-agent.prev /etc/systemd/system/centrunk-agent-rollback.* \
        /usr/local/bin/.centrunk-agent.* /etc/systemd/system/centrunk-agent.service \
        /etc/systemd/system/.centrunk-agent.* /etc/systemd/system/centrunk.*.service /opt/centrunk
    mkdir -p /opt/centrunk/configs /etc/systemd/system
    chown 1000:1000 /opt/centrunk/configs
    chmod 0775 /opt/centrunk/configs
    rm -rf "${T_STATE:?}/bin" "${T_STATE:?}/raw"
    rm -f "$T_STATE/token" "$T_STATE/netbird_key" "$T_STATE/register_status" "$T_STATE/manifest.json"
    mkdir -p "$T_STATE/raw/systemd"
    cp "$REPO_DIR"/systemd/*.service "$T_STATE/raw/systemd/"
    : > "$T_STATE/requests.log"
    : > "$T_SYSTEMCTL_LOG"
    : > /tmp/apt.log
    rm -f "$T_FAKEBIN/uname"
}

# Source install.sh for its functions (main does not run) and point it at the
# fake myCTRS and the fake host commands.
load_installer() {
    set --
    # shellcheck source=install.sh
    INSTALL_SH_SOURCE_ONLY=1 source "$REPO_DIR/install.sh"
    CTRS_URL="$T_URL"
    INSTALLER_REPO_RAW="${T_URL}/raw"
    PATH="${T_FAKEBIN}:${PATH}"
}

# A whole installer run as a process, like on a real host, with every slow or
# networked step skipped or faked.
run_full_install() {
    env -u INSTALL_SH_SOURCE_ONLY PATH="${T_FAKEBIN}:${PATH}" SUDO_USER="$T_USER" \
        bash "$REPO_DIR/install.sh" -y --skip-netbird --skip-services \
        --skip-firmware-build --skip-platform-check --skip-user-setup \
        --skip-upgrade --ctrs-url "$T_URL"
}

T_VERSION="0.1.2-decba95ec3f6"
T_SHA_A="$(printf 'a%.0s' {1..64})"
T_SHA_B="$(printf 'b%.0s' {1..64})"

# new_key NAME: a fresh ed25519 key in $T_KEYS/NAME.pem; prints its raw public
# key in base64 (the format of the agent's pubkey.txt).
new_key() {
    openssl genpkey -algorithm ed25519 -out "$T_KEYS/$1.pem" 2>/dev/null
    openssl pkey -in "$T_KEYS/$1.pem" -pubout -outform DER | tail -c 32 | base64 -w0
}

# write_manifest KEYNAME VERSION SHA_AMD64 SHA_ARM64: $T_STATE/manifest.json
# signed by KEYNAME over the agent's canonical text; empty KEYNAME = unsigned.
write_manifest() {
    local key="$1" version="$2" amd64="$3" arm64="$4" sig=""
    printf 'centrunk-agent-manifest/v1\nversion=%s\nlinux-amd64=%s\nlinux-arm64=%s\n' \
        "$version" "$amd64" "$arm64" > "$T_KEYS/msg"
    if [[ -n "$key" ]]; then
        sig=$(openssl pkeyutl -sign -inkey "$T_KEYS/$key.pem" -rawin -in "$T_KEYS/msg" | base64 -w0)
    fi
    jq -n --arg v "$version" --arg a "$amd64" --arg r "$arm64" --arg s "$sig" \
        '{version: $v, sha256: {"linux-amd64": $a, "linux-arm64": $r}}
         + (if $s == "" then {} else {signature: $s} end)' > "$T_STATE/manifest.json"
}

T_TOKEN2="cta_ZyXwVuTsRqPoNmLkJiHgFeDcBa9876543210-_ZyXwV"

t_arch() {
    case "$(uname -m)" in
        aarch64) echo "linux-arm64" ;;
        *) echo "linux-amd64" ;;
    esac
}

# use_key NAME: a fresh key NAME becomes the installer's only embedded key.
use_key() {
    AGENT_MANIFEST_PUBKEY=$(new_key "$1")
    AGENT_MANIFEST_PUBKEY2=""
    AGENT_MANIFEST_PUBKEY_BACKUP=""
}

# setup_agent_release KEYNAME [LABEL]: fake agent binaries for both arches and
# a manifest over their sha256, signed by KEYNAME.
setup_agent_release() {
    local arch label="${2:-v1}"
    mkdir -p "$T_STATE/bin"
    for arch in linux-amd64 linux-arm64; do
        printf '#!/bin/sh\necho fake centrunk-agent %s %s\n' "$arch" "$label" > "$T_STATE/bin/$arch"
    done
    write_manifest "$1" "$T_VERSION" \
        "$(sha256sum < "$T_STATE/bin/linux-amd64" | cut -d' ' -f1)" \
        "$(sha256sum < "$T_STATE/bin/linux-arm64" | cut -d' ' -f1)"
}

# run_agent_install OUT: install and start the site agent with T_TOKEN, output
# to OUT; the token must never be printed.
run_agent_install() {
    SITE_AGENT_TOKEN="$T_TOKEN"
    install_site_agent > "$1" 2>&1
    start_site_agent >> "$1" 2>&1
    assert_not_contains "$1" "$T_TOKEN"
}

# Nothing of the agent on the host, and the configs dir as reset_host left it.
assert_agent_not_installed() {
    assert_absent /etc/centrunk-agent
    assert_absent /usr/local/bin/centrunk-agent
    assert_absent /etc/systemd/system/centrunk-agent.service
    assert_eq "$(find /usr/local/bin /etc/systemd/system -maxdepth 1 -name '.centrunk-agent.*' | wc -l)" "0"
    assert_not_contains "$T_SYSTEMCTL_LOG" "centrunk-agent"
    assert_mode /opt/centrunk/configs 775 "$T_USER"
}
