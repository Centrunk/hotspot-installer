# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154  # globals come from tests/lib.sh and install.sh
#
# Manifest verification must accept exactly what the Go agent accepts
# (agent/internal/manifest: Message, Parse, Verify) and fail closed otherwise.

verify_fixture() {
    agent_verify_manifest "$T_STATE/manifest.json" "$(mktemp -d)"
}

# Tamper with the fixture after signing: jq filter $1.
tamper() {
    jq "$1" "$T_STATE/manifest.json" > "$T_STATE/manifest.tmp"
    mv "$T_STATE/manifest.tmp" "$T_STATE/manifest.json"
}

test_manifest_message_matches_agent_bytes() {
    # The text agent/internal/manifest.Message signs, written out literally.
    printf 'centrunk-agent-manifest/v1\nversion=0.1.2-decba95ec3f6\nlinux-amd64=%s\nlinux-arm64=%s\n' \
        "$T_SHA_A" "$T_SHA_B" > "$T_OUT/msg.want"
    agent_manifest_message "0.1.2-decba95ec3f6" "$T_SHA_A" "$T_SHA_B" > "$T_OUT/msg.got"
    cmp -s "$T_OUT/msg.want" "$T_OUT/msg.got" || fail "message bytes differ from the agent's"
}

test_embedded_keys_are_well_formed() {
    agent_write_pubkey_pem "$AGENT_MANIFEST_PUBKEY" "$T_OUT/k1.pem" || fail "AGENT_MANIFEST_PUBKEY is malformed"
    openssl pkey -pubin -in "$T_OUT/k1.pem" -noout || fail "openssl rejects AGENT_MANIFEST_PUBKEY"
    if [[ -n "$AGENT_MANIFEST_PUBKEY2" ]]; then
        agent_write_pubkey_pem "$AGENT_MANIFEST_PUBKEY2" "$T_OUT/k2.pem" || fail "AGENT_MANIFEST_PUBKEY2 is malformed"
        openssl pkey -pubin -in "$T_OUT/k2.pem" -noout || fail "openssl rejects AGENT_MANIFEST_PUBKEY2"
    fi
    agent_write_pubkey_pem "$AGENT_MANIFEST_PUBKEY_BACKUP" "$T_OUT/k3.pem" || fail "AGENT_MANIFEST_PUBKEY_BACKUP is malformed"
    openssl pkey -pubin -in "$T_OUT/k3.pem" -noout || fail "openssl rejects AGENT_MANIFEST_PUBKEY_BACKUP"
}

test_manifest_signed_by_current_key_verifies() {
    AGENT_MANIFEST_PUBKEY=$(new_key current)
    AGENT_MANIFEST_PUBKEY2=""
    write_manifest current "$T_VERSION" "$T_SHA_A" "$T_SHA_B"
    assert_eq "$(verify_fixture)" "$T_VERSION $T_SHA_A $T_SHA_B"
}

test_manifest_signed_by_rotation_key_verifies() {
    AGENT_MANIFEST_PUBKEY=$(new_key current)
    AGENT_MANIFEST_PUBKEY2=$(new_key next)
    write_manifest next "$T_VERSION" "$T_SHA_A" "$T_SHA_B"
    assert_eq "$(verify_fixture)" "$T_VERSION $T_SHA_A $T_SHA_B"
}

test_manifest_signed_by_backup_key_verifies() {
    use_key current
    AGENT_MANIFEST_PUBKEY_BACKUP=$(new_key backup)
    write_manifest backup "$T_VERSION" "$T_SHA_A" "$T_SHA_B"
    assert_eq "$(verify_fixture)" "$T_VERSION $T_SHA_A $T_SHA_B"
}

test_malformed_backup_key_refuses_everything() {
    use_key current
    AGENT_MANIFEST_PUBKEY_BACKUP="garbage"
    write_manifest current "$T_VERSION" "$T_SHA_A" "$T_SHA_B"
    assert_fails verify_fixture
}

test_manifest_signed_by_unknown_key_refused() {
    AGENT_MANIFEST_PUBKEY=$(new_key current)
    AGENT_MANIFEST_PUBKEY2=""
    new_key other >/dev/null
    write_manifest other "$T_VERSION" "$T_SHA_A" "$T_SHA_B"
    assert_fails verify_fixture
    assert_eq "$(verify_fixture)" ""
}

test_tampered_manifest_refused() {
    AGENT_MANIFEST_PUBKEY=$(new_key current)
    write_manifest current "$T_VERSION" "$T_SHA_A" "$T_SHA_B"
    tamper '.sha256["linux-amd64"] = "'"$T_SHA_B"'"'
    assert_fails verify_fixture
}

test_unsigned_manifest_refused() {
    AGENT_MANIFEST_PUBKEY=$(new_key current)
    write_manifest "" "$T_VERSION" "$T_SHA_A" "$T_SHA_B"
    assert_fails verify_fixture
}

test_badly_encoded_signature_refused() {
    AGENT_MANIFEST_PUBKEY=$(new_key current)
    write_manifest current "$T_VERSION" "$T_SHA_A" "$T_SHA_B"
    tamper '.signature = "not base64!"'
    assert_fails verify_fixture
}

test_extra_arch_refused() {
    AGENT_MANIFEST_PUBKEY=$(new_key current)
    write_manifest current "$T_VERSION" "$T_SHA_A" "$T_SHA_B"
    tamper '.sha256["linux-riscv64"] = "'"$T_SHA_A"'"'
    assert_fails verify_fixture
}

test_signed_but_malformed_shapes_refused() {
    AGENT_MANIFEST_PUBKEY=$(new_key current)
    # Validly signed, but not what the agent's manifest.Parse accepts
    write_manifest current "1.2" "$T_SHA_A" "$T_SHA_B"
    assert_fails verify_fixture
    write_manifest current "$T_VERSION" "${T_SHA_A^^}" "$T_SHA_B"
    assert_fails verify_fixture
    write_manifest current "$T_VERSION" "abc" "$T_SHA_B"
    assert_fails verify_fixture
}

test_malformed_rotation_key_refuses_everything() {
    # The agent refuses all manifests when pubkey2.txt is non-empty but malformed
    AGENT_MANIFEST_PUBKEY=$(new_key current)
    AGENT_MANIFEST_PUBKEY2="garbage"
    write_manifest current "$T_VERSION" "$T_SHA_A" "$T_SHA_B"
    assert_fails verify_fixture
}

test_non_json_manifest_refused() {
    AGENT_MANIFEST_PUBKEY=$(new_key current)
    printf 'not json\n' > "$T_STATE/manifest.json"
    assert_fails verify_fixture
}
