# Centrunk DVMHost Installer

## Project Overview

Automated installation script for [DVMHost](https://github.com/DVMProject/dvmhost) on Raspberry Pi OS (64-bit). The installer sets up a P25 trunked radio system hotspot including VPN connectivity, pre-built binaries, firmware compilation, UART/Bluetooth configuration, and systemd services.

**Repository:** `Centrunk/hotspot-installer`

## Project Structure

```
install.sh               # Main installer script (bash, runs as root)
test-local.sh            # Local end-to-end test using Docker/Podman + QEMU ARM64
systemd/
  centrunk.cc.service    # Control Channel systemd unit
  centrunk.vc.service    # Voice Channel systemd unit
  centrunk-agent.service # Site agent unit (byte copy of myctrs agent/systemd/centrunk-agent.service)
tests/
  run.sh                 # Site-agent test runner (root, throwaway containers only)
  run-in-container.sh    # Runs run.sh in Docker/Podman
  lib.sh                 # Shared helpers and assertions
  fake_ctrs.py           # Fake myCTRS server
  test_*.sh              # Test cases
  check-agent-sync.sh    # Compares embedded keys and unit with a myctrs checkout
keys/
  ctrs.pub               # Public SSH key for ctrs service account (Ansible automation)
.github/workflows/
  test-install.yml       # CI: ARM64 Pi OS test, shellcheck, x86 logic test, Discord notifications
README.md                # User-facing documentation
TODO.md                  # Project backlog
```

## Installation Script Requirements

### Target Platform
- Raspberry Pi OS 64-bit (Bookworm or Trixie) on Raspberry Pi 4 or newer (Pi 4/400/5/500/CM4/CM5; a Pi 3 or older fails `check_platform`), **or** generic Debian Trixie 64-bit
- Architecture: `aarch64` or `x86_64` accepted; script also maps `armhf` for binary downloads
- Minimum 1GB RAM (floor 850,000 kB `MemTotal`) (`check_memory`, overridable warning; bypassed by `--skip-platform-check`)
- Platform check validates: 64-bit arch (aarch64/x86_64), OS is Raspberry Pi OS (via `/etc/rpi-issue`, `PRETTY_NAME`, or `ID=raspbian`) or generic Debian (`ID=debian`), codename (Pi OS: Bookworm/Trixie; Debian: Trixie only), 64-bit OS, and on Pi hardware (`/proc/device-tree/model` starts with `Raspberry Pi`) a generation of 4 or newer; no device tree (x86, containers) skips the model check
- On non-Pi hardware the Pi-only steps (firmware build, console-param strip, bluetooth/UART disable) self-skip via their existing `/boot/firmware` and `/proc/device-tree/model` guards

### Installation Flow (in order)
1. `check_root` - Must run as root
2. `check_platform` - Verify Pi OS Bookworm/Trixie or Debian Trixie, 64-bit aarch64/x86_64, Pi 4 or newer on Pi hardware (skippable)
2a. `check_memory` - Verify minimum 1GB RAM (overridable warning; skipped by `--skip-platform-check`)
3. `setup_ctrs_user` - Create `ctrs` service account with passwordless sudo, SSH key-only auth, sshd Match block (requires user consent)
3a. `stop_running_services` - Stop any running centrunk units before touching the install
4. `install_prerequisites` - apt packages: git, curl, wget, jq, unzip, xz-utils, stm32flash, make, gcc-arm-none-eabi, binutils-arm-none-eabi, libnewlib-arm-none-eabi, gpg, sudo, ca-certificates, vim, libdw-dev
4a. `upgrade_system` - `apt-get upgrade -y` of all installed packages (skipped by `--skip-upgrade`; non-fatal on failure)
4b. `remove_osquery` - Purge osquery and its apt repo from previously-provisioned devices
5. `install_netbird` - VPN client via `pkgs.netbird.io/install.sh` (skips if already running)
6. `create_directories` - `/opt/centrunk/{dvmhost,configs}`, `/var/log/centrunk/`
7. `clone_firmware` - Clone `DVMProject/dvmfirmware-hs` to `/opt/centrunk/dvmfirmware-hs`
8. `build_firmware` - Clean then build `mmdvm-hs-hat-dual` target via `Makefile.STM32FX`
9. `remove_console_params` - Strip `console=` params from boot cmdline
10. `disable_bluetooth` - Pi model-specific dtoverlay config, disable/mask BT and serial services
11. `install_dvmhost` - Download pre-built binary from `Centrunk/dvmbins` (arch-specific `.tar.xz`)
12. `setup_device_config` - Device authorization flow: register with CTRS server, display code, poll for authorization, download and extract config ZIP to `/opt/centrunk/configs/`. Also captures the `X-Netbird-Setup-Key` and `X-Netbird-Hostname` response headers, and caches the latter to `/opt/centrunk/netbird-hostname`. Also reads `X-Site-Agent-Token` into `SITE_AGENT_TOKEN` (memory only, never printed). **Without a claim token the flow is exactly the original one** (interactive or `-y`): any register/poll failure or an `expired` code exits, and existing configs trigger the overwrite prompt on `/dev/tty`. With a claim token, `claim_token_pairing` runs instead: it re-registers on `expired`/401/404 and retries network errors, 403/429 and 5xx with backoff capped at 60s; `consumed` is fatal, as is a rejected token (register HTTP 410, or a response without `claimed: true`). A claimed device is approved on the myCTRS Hotspot Claims page, `/device/claims/`. With a token, existing configs are kept and pairing is skipped (no prompt). `-y` alone changes none of this
12a. `load_netbird_hostname` - Recover the cached device name when this run never reached CTRS (`--skip-device-setup`, or declining the overwrite prompt). A name from the current run always wins
12b. `set_hostname` - Rename the box to the `X-Netbird-Hostname` value, but **only** if the current hostname is still the stock `raspberrypi`; a deliberately-set hostname is left alone
13. `install_services` - Download systemd units from this repo's raw GitHub URL, enable (don't start; `start_services` does). A failed download calls `connect_netbird` before `exit 1`, because the setup key is only in memory and a claim-token rerun never gets a new one
13a. `fix_permissions` - Apply ownership/permissions across the install tree
13b. `install_site_agent` - Only when the download returned `X-Site-Agent-Token` (the site is in a myCTRS rollout ring). Fetches `${CTRS_URL}/api/agent/manifest.json`, verifies its ed25519 signature against `AGENT_MANIFEST_PUBKEY`/`AGENT_MANIFEST_PUBKEY2`/`AGENT_MANIFEST_PUBKEY_BACKUP` (any may sign) with `openssl pkeyutl -verify -rawin` (fails closed), downloads `/api/agent/bin/linux-<arch>` and checks its sha256, then writes `/etc/centrunk-agent/{token (0600), config.json}`, `/usr/local/bin/centrunk-agent`, the unit, clears a pending agent self-update rollback (`agent_clear_rollback`: `centrunk-agent.prev` and the `centrunk-agent-rollback` units), makes `/opt/centrunk/configs` root:root 0755 and enables `centrunk-agent.service` (`start_site_agent` starts it). Runs after `fix_permissions` so that chown does not undo the configs dir ownership. Any failure: nothing installed, red summary line, install continues with exit 0. Without a token: no output, no files, no requests. `--skip-services` skips it.
13c. `connect_netbird` - `netbird up` with the setup key, passing `--hostname "$NETBIRD_HOSTNAME"` so the VPN peer name is correct regardless of the system hostname. Must stay after every download: joining can change the host's DNS
13d. `start_services` - Start the units `install_services` enabled; a failed start only warns
13e. `start_site_agent` - Restart `centrunk-agent.service` if this run installed it; a failure gives a red summary line, exit 0
14. `print_summary` - Show next steps including Netbird setup key and reboot reminder

### CLI Options
- `--skip-netbird` - Skip VPN installation
- `--skip-services` - Skip systemd service setup
- `--skip-firmware-build` - Skip firmware compilation
- `--skip-platform-check` - Bypass platform verification (for testing)
- `--skip-device-setup` - Skip device authorization config provisioning
- `--skip-user-setup` - Skip ctrs service account creation
- `--skip-upgrade` - Skip the full package upgrade (used by CI and `test-local.sh`, where the emulated run would otherwise be very slow)
- `--ctrs-url <url>` - CTRS server URL (default: `https://my.centrunk.net`); also settable via `CTRS_URL` env var
- `--claim-token-file <path>` - myCTRS claim token for headless pairing (also `CTRS_CLAIM_TOKEN_FILE`). Read and validated (`^[A-Za-z0-9_-]+$`) early by `load_claim_token`; sent as JSON `{"claim_token": ...}` on curl's stdin, never argv. Without it the register request is unchanged
- `-y` / `--yes` - Non-interactive mode (explicit only; not auto-detected)
- `--help` - Show usage

### One-liner Support
Piping does not enable non-interactive mode; pass `-y` for that. Interactive prompts read from `/dev/tty`, so they still work under `curl | sudo bash`. Service files are downloaded from the raw GitHub URL rather than relying on local files.

## Directory Layout on Target

```
/opt/centrunk/
├── dvmhost/dvmhost          # Pre-built binary
├── dvmfirmware-hs/          # Firmware source (cloned from DVMProject)
├── netbird-hostname         # Cached CTRS-assigned device name (survives re-provisioning)
└── configs/
    ├── configCC.yml          # Control Channel config (user-created)
    └── configVC.yml          # Voice Channel config (user-created)
/var/log/centrunk/            # Log directory
/etc/centrunk-agent/          # Site agent only: token (0600), config.json
/usr/local/bin/centrunk-agent # Site agent only
/var/lib/centrunk-agent/      # Site agent state (created by the agent)
```

On agent hosts `configs/` is root:root 0755.

## Systemd Services
- `centrunk.cc.service` - Control Channel: runs `/opt/centrunk/dvmhost/dvmhost -c /opt/centrunk/configs/configCC.yml`
- `centrunk.vc.service` - Voice Channel: runs `/opt/centrunk/dvmhost/dvmhost -c /opt/centrunk/configs/configVC.yml`
- Both: `Type=forking`, `Restart=on-abnormal`, `User=root`
- `centrunk-agent.service` - Site agent; installed only with a token. The dash keeps it out of every `centrunk.*.service` cleanup; the agent manages the `centrunk.*` units after its first apply.

## Coding Conventions

### Bash Style
- `set -e` at top of all scripts
- Color constants: `RED`, `GREEN`, `YELLOW`, `NC`
- Status functions: `print_status()` (green), `print_warning()` (yellow), `print_error()` (red)
- Each logical step is its own function called from `main()`
- Use `[[ ]]` for conditionals, not `[ ]`
- Quote all variable expansions
- Use `local` for function-scoped variables
- Idempotent: check if directories/services exist before creating
- Cleanup temp files with `rm -rf "$temp_dir"` after use

### Idempotent
- Script should be able to be re-run successfully
- Each re-run should "reset" everything except the configCC.yml and configVC.yml
- If NetBird is installed and working, don't touch it.

### Error Handling
- `set -e` for fail-fast
- Critical failures call `print_error` then `exit 1`
- Non-critical issues use `print_warning` and continue
- Platform check allows interactive override in non-pipe mode

## CI/CD Pipeline

### Jobs (`.github/workflows/test-install.yml`)
1. **test-install-arm64** - Real Raspberry Pi OS image via `pguyot/arm-runner-action@v2`, runs full install with `--skip-netbird --skip-services --skip-upgrade`
2. **test-syntax** - `shellcheck -x install.sh tests/*.sh`, validates systemd unit structure (`[Unit]`, `[Service]`, `[Install]` sections)
3. **test-install-x86** - `bash -n` syntax check, `--help` flag test
4. **test-agent** - debian bookworm + trixie containers, `tests/run.sh`
5. **notify-discord** - Posts results to Discord via separate webhooks for success (`DISCORD_WEBHOOK_SUCCESS`) and failure (`DISCORD_WEBHOOK_FAILURE`)

### Triggers
- Push to `main`/`master`
- Pull requests to `main`/`master`
- Manual `workflow_dispatch`

## Testing

### Site agent tests
`tests/run-in-container.sh` (Docker/Podman) runs the site-agent tests as root in throwaway containers; `tests/run.sh` refuses to run elsewhere.
`tests/fixtures/kat/` holds manifests signed by the Go agent's `manifest.Sign` with a throwaway key (public key only) and the `manifest.Message` bytes, so CI checks byte-for-byte openssl compatibility without Go.

### Local Testing (`test-local.sh`)
- Uses Docker/Podman with QEMU ARM64 emulation
- Runs `debian:bookworm-slim` container with `--skip-netbird --skip-services --skip-platform-check --skip-upgrade`
- Verifies: directory structure, binary existence, binary is executable, binary architecture

### Verification Checks
After installation, verify:
- Directories exist: `/var/log/centrunk`, `/opt/centrunk`, `/opt/centrunk/configs`, `/opt/centrunk/dvmhost`
- Binary exists at `/opt/centrunk/dvmhost/dvmhost` and is executable
- Binary is correct architecture (`file` command)

## Key URLs
- Binary downloads: `https://github.com/Centrunk/dvmbins/raw/master/dvmhost-{arch}.tar.xz`
- Installer repo raw: `https://raw.githubusercontent.com/Centrunk/hotspot-installer/main/`
- Firmware source: `https://github.com/DVMProject/dvmfirmware-hs`
- Netbird management: `https://netbird.centrunk.net`

## Site agent hosts and reruns

`fix_permissions` hands `/opt/centrunk` to the sudo user, but when `/etc/centrunk-agent/token` exists it then restores `/opt/centrunk/configs` to `root:root` `0755` (the agent refuses a configs dir that is not root-owned or is group/other-writable). Hosts without that token file behave exactly as before. A rerun with a token keeps unrelated `config.json` keys (e.g. `log_level`) and only sets `server`. Agent fetches use `curl -q` (no `~/.curlrc`), and the unit is accepted only with exactly one `Exec*` line, the expected `ExecStart=`.

## Site agent key sync

The embedded keys and `systemd/centrunk-agent.service` must equal myctrs `agent/internal/manifest/pubkey.txt`, `pubkey2.txt`, `pubkey_backup.txt` (the offline backup key) and `agent/systemd/centrunk-agent.service`. On every myctrs key rotation step that changes `pubkey*.txt` (site-agent.md, Key rotation), update `install.sh` in the same window and run `tests/check-agent-sync.sh /path/to/myctrs`. A mismatch makes every new install fail closed (no agent). The check is manual: myctrs is private, so there is no CI job for it.
