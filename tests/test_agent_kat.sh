# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154  # globals come from tests/lib.sh and install.sh
#
# Known-answer vectors from the Go agent: tests/fixtures/kat holds manifests
# signed by agent/internal/manifest.Sign with a throwaway test key (only the
# public key is kept), and the bytes of manifest.Message for each. They pin
# the installer's openssl verification to the agent's, without Go in CI.
# Regenerate (rarely needed): sign a few manifests with manifest.Sign and
# write manifest.Message(version, sha256) next to each as goodN.msg.

KAT_DIR="${REPO_DIR}/tests/fixtures/kat"

kat_use_test_key() {
    AGENT_MANIFEST_PUBKEY=$(cat "$KAT_DIR/pubkey.b64")
    AGENT_MANIFEST_PUBKEY2=""
    AGENT_MANIFEST_PUBKEY_BACKUP=""
}

test_go_signed_manifests_verify() {
    local i m version amd64 arm64 work
    kat_use_test_key
    work=$(mktemp -d)
    for i in 0 1 2 3; do
        m="$KAT_DIR/good$i.json"
        version=$(jq -r .version "$m")
        amd64=$(jq -r '.sha256["linux-amd64"]' "$m")
        arm64=$(jq -r '.sha256["linux-arm64"]' "$m")
        # The message is byte-identical to Go's manifest.Message
        cmp -s <(agent_manifest_message "$version" "$amd64" "$arm64") "$KAT_DIR/good$i.msg" \
            || fail "good$i: message bytes differ from the Go agent's"
        assert_eq "$(agent_verify_manifest "$m" "$work")" "$version $amd64 $arm64"
    done
}

test_go_signed_manifest_tampered_refused() {
    local i work
    kat_use_test_key
    work=$(mktemp -d)
    for i in 0 1 2 3; do
        # One digest changed, signature untouched
        jq '.sha256["linux-arm64"] |= (if startswith("0") then "1" else "0" end) + .[1:]' \
            "$KAT_DIR/good$i.json" > "${T_OUT}/kat-bad$i.json"
        assert_fails agent_verify_manifest "${T_OUT}/kat-bad$i.json" "$work"
        # Version changed
        jq '.version = "9.9.9"' "$KAT_DIR/good$i.json" > "${T_OUT}/kat-badv$i.json"
        assert_fails agent_verify_manifest "${T_OUT}/kat-badv$i.json" "$work"
    done
}

test_go_signed_manifest_refused_by_other_key() {
    local work
    work=$(mktemp -d)
    # The embedded production key did not sign the test fixtures
    assert_fails agent_verify_manifest "$KAT_DIR/good0.json" "$work"
}
