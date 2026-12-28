#!/bin/bash
# One installer journey, inside a throwaway virtual Mac. install-tests-vm.sh starts it.
set -euo pipefail

fail() { echo "$*" >&2; exit 1; }

[ "$(sysctl -n kern.hv_vmm_present 2>/dev/null)" = 1 ] || fail "this replaces the installed gas, so it runs only in a virtual machine"
[ "${GAS_INSTALL_TESTS:-}" = 1 ] || fail "set GAS_INSTALL_TESTS=1, see install-tests-vm.sh"
[ $# -eq 4 ] || fail "usage: install-tests-guest.sh <journey> <shared folder> <new version> <old version>"
JOURNEY=$1 SHARE=$2 NEW=$3 OLD=$4

DOMAIN=com.gilad.agentusage
APP=/Applications/gas.app
UPDATES="$HOME/Library/Caches/com.gilad.agentusage/updates"
OUT=/private/tmp/gas-install-tests
FEED_LOG="$OUT/feed.log"
LOCAL_SSH=(ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR "$USER@localhost")
mkdir -p "$OUT"
cp -R "$SHARE/scripts" "$SHARE/new" "$SHARE/old" "$OUT/"

evidence() {
  local rc=$?
  [ "$rc" != 0 ] || return 0
  "${LOCAL_SSH[@]}" screencapture -x "$OUT/screen.png" >/dev/null 2>&1 || true
  gas_ui text > "$OUT/popup.txt" 2>&1 || true
  cp /var/log/install.log "$OUT/" 2>/dev/null || true
  rm -rf "$OUT/scripts" "$OUT/new" "$OUT/old" "$OUT/cert"
}
trap evidence EXIT

wait_for() {
  local seconds=$1 what=$2 end=$((SECONDS + $1))
  shift 2
  until "$@"; do
    [ "$SECONDS" -lt "$end" ] || fail "not in $seconds s: $what"
    sleep 1
  done
}

# This image lets an SSH session control System Events; without one macOS asks a person first.
allow_ui() {
  mkdir -p "$HOME/.ssh"
  chmod 700 "$HOME/.ssh"
  ssh-keygen -q -t ed25519 -N '' -f "$HOME/.ssh/id_ed25519" <<<y >/dev/null
  cat "$HOME/.ssh/id_ed25519.pub" >> "$HOME/.ssh/authorized_keys"
  chmod 600 "$HOME/.ssh/authorized_keys"
  "${LOCAL_SSH[@]}" true || fail "no SSH from the machine to itself"
}
gas_ui() { "${LOCAL_SSH[@]}" "$(printf '%q ' "$OUT/scripts/mac/gas-ui.sh" "$@")"; }

start_feed() {
  "$OUT/scripts/e2e/make-feed-cert.sh" "$OUT/cert"
  sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain "$OUT/cert/ca.pem" || fail "the test certificate was not accepted"
  local host
  for host in api.github.com github.com release-assets.githubusercontent.com eu.i.posthog.com; do
    printf '127.0.0.1 %s\n::1 %s\n' "$host" "$host"
  done | sudo tee -a /etc/hosts >/dev/null
  sudo dscacheutil -flushcache
  sudo killall -HUP mDNSResponder || true
  : > "$FEED_LOG"
  sudo nohup python3 "$OUT/scripts/e2e/update-feed.py" --version "$NEW" --installed "$OLD" --files "$OUT/new" --cert "$OUT/cert" \
    --log "$FEED_LOG" "$@" >"$OUT/feed.out" 2>&1 &
  wait_for 20 "the release feed starts" grep -q '^READY$' "$FEED_LOG"
}

gas_pids() { pgrep -x AgentUsageApp || true; }
gas_runs() { [ -n "$(gas_pids)" ]; }
gas_is_gone() { [ -z "$(gas_pids)" ]; }
stop_gas() {
  pkill -TERM -x AgentUsageApp || true
  wait_for 10 "gas quits" gas_is_gone
}
app_version() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist"; }

check_running() {
  local version=$1 pid
  wait_for 20 "gas runs" gas_runs
  # A second copy would show up within moments of the first.
  sleep 3
  pid=$(gas_pids)
  [ "$(wc -l <<<"$pid" | tr -d ' ')" = 1 ] || fail "more than one gas runs: $(tr '\n' ' ' <<<"$pid")"
  [ "$(app_version)" = "$version" ] || fail "gas $(app_version) is installed, not $version"
  [ "$(ps -o user= -p "$pid" | tr -d ' ')" = "$USER" ] || fail "gas does not run as the signed-in user"
  case "$(ps -o comm= -p "$pid")" in "$APP"/*) ;; *) fail "gas runs from $(ps -o comm= -p "$pid")" ;; esac
}

seed_settings() {
  defaults write $DOMAIN panelExtended -bool true
  defaults write $DOMAIN usageDisplay used
  defaults write $DOMAIN desktopPanelOriginX -float 120
  defaults write $DOMAIN desktopPanelOriginY -float 240
  defaults write $DOMAIN setupShown -bool true
  defaults write $DOMAIN analyticsDisabled -bool true
  defaults write $DOMAIN privacyNoticeSeenRevision -int 1000
}
check_settings() {
  local pair
  for pair in panelExtended=1 usageDisplay=used desktopPanelOriginX=120 desktopPanelOriginY=240 setupShown=1 analyticsDisabled=1; do
    [ "$(defaults read $DOMAIN "${pair%%=*}" 2>/dev/null)" = "${pair#*=}" ] || fail "the setting ${pair%%=*} is '$(defaults read $DOMAIN "${pair%%=*}" 2>&1)', not '${pair#*=}'"
  done
}
check_no_analytics() { ! grep -q '^eu\.i\.posthog\.com ' "$FEED_LOG" || fail "gas sent analytics"; }

install_pkg() { sudo installer -pkg "$1" -target / || fail "the installer failed: $1"; }

old_gas_with_settings() {
  install_pkg "$OUT/old/gas-$OLD.pkg"
  check_running "$OLD"
  stop_gas
  seed_settings
  open "$APP"
  check_running "$OLD"
}

click_update() {
  wait_for 90 "gas asks for the latest release" grep -Eq "^(api\.github\.com GET /repos|github\.com GET)/gilador/gas/releases/latest gas/$OLD\$" "$FEED_LOG"
  gas_ui open-popup
  gas_ui wait-text "gas $NEW is available"
  gas_ui click Update "gas $NEW is available"
}

journey_I01() {
  install_pkg "$OUT/new/gas-$NEW.pkg"
  check_running "$NEW"
  gas_ui open-popup
  gas_ui wait-text Claude
}

journey_I01_dmg() {
  local mount="$OUT/dmg"
  mkdir -p "$mount"
  hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$OUT/new/gas-$NEW.dmg" >/dev/null || fail "the disk image does not open"
  ditto "$mount/gas.app" "$APP"
  hdiutil detach "$mount" -force >/dev/null
  open "$APP"
  check_running "$NEW"
  gas_ui open-popup
  gas_ui wait-text Claude
}

journey_I02() {
  old_gas_with_settings
  local before
  before=$(gas_pids)
  install_pkg "$OUT/new/gas-$NEW.pkg"
  check_running "$NEW"
  [ "$(gas_pids)" != "$before" ] || fail "the old gas still runs"
  check_settings
}

journey_I03() {
  old_gas_with_settings
  click_update
  local file="$UPDATES/gas-$NEW.pkg"
  wait_for 60 "Apple's Installer opens" pgrep -x Installer
  cmp "$file" "$OUT/new/gas-$NEW.pkg" || fail "the downloaded file is not the published one"
  grep -q "^release-assets.githubusercontent.com GET /gas-$NEW.pkg " "$FEED_LOG" || fail "gas did not download the update"
  pkill -x Installer
  install_pkg "$file"
  check_running "$NEW"
  check_settings
  wait_for 90 "the new gas asks for the latest release" grep -q "^github.com GET /gilador/gas/releases/latest gas/$NEW\$" "$FEED_LOG"
  gas_ui open-popup
  gas_ui wait-text Claude
  local text
  text=$(gas_ui text)
  [[ "$text" == *Claude* ]] || fail "the popup closed too early"
  [[ "$text" != *"is available"* ]] || fail "the new gas still offers an update"
}

journey_I04() {
  old_gas_with_settings
  local before
  before=$(gas_pids)
  click_update
  gas_ui wait-text "Update failed: the checksum does not match" 60
  ! pgrep -x Installer >/dev/null || fail "Apple's Installer opened for a bad download"
  [ -z "$(find "$UPDATES" -name '*.pkg' 2>/dev/null)" ] || fail "the bad download was saved"
  [ "$(gas_pids)" = "$before" ] || fail "the old gas does not run any more"
  check_running "$OLD"
}

# Before gas ever runs, so that no journey reaches PostHog.
defaults write $DOMAIN analyticsDisabled -bool true
allow_ui
case "$JOURNEY" in
  I01) start_feed; journey_I01 ;;
  I01-dmg) start_feed; journey_I01_dmg ;;
  I02) start_feed; journey_I02 ;;
  I03) start_feed; journey_I03 ;;
  I04) start_feed --corrupt; journey_I04 ;;
  *) fail "unknown journey '$JOURNEY'" ;;
esac
check_no_analytics
