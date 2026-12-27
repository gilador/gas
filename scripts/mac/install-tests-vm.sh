#!/bin/bash
# Installs, updates and breaks gas in throwaway virtual Macs, so the gas on this Mac is never touched.
# Exit codes: 0 all passed, 1 a journey failed, 2 wrong use, 3 it could not run.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)

BASE=gas-install-base
IMAGE=ghcr.io/cirruslabs/macos-tahoe-base@sha256:f747a1980f560701c3f91ea5559371df4d12d2ff78a4b0bf34ba2d48135bb51a
JOURNEYS="I01 I01-dmg I02 I03 I04"
TART="${GAS_TART:-tart}"
REPO=gilador/gas
OUT="${GAS_INSTALL_OUT:-$ROOT/build/install-tests}"
BOOT_TIMEOUT="${GAS_BOOT_TIMEOUT:-180}"

usage() {
  cat >&2 <<'USAGE'
usage: scripts/mac/install-tests-vm.sh prepare
       scripts/mac/install-tests-vm.sh run (--files <dir> | --run <release run id> | --build) [--version <version>] [--from <tag>] [--only <journey>]
USAGE
  exit 2
}
wrong() { echo "install-tests-vm.sh: $*" >&2; exit 2; }
cannot() { echo "install-tests-vm.sh: could not run: $*" >&2; exit 3; }

has_machine() { "$TART" list --quiet | grep -qx "$1"; }
need_tart() { command -v "$TART" >/dev/null 2>&1 || cannot "Tart is not installed (brew install openai/tools/tart)"; }

prepare() {
  need_tart
  if has_machine "$BASE"; then
    echo "$BASE is already there"
    return
  fi
  "$TART" clone "$IMAGE" "$BASE"
}

WORK="" VM="" VM_PID="" TREE=""
drop_machine() {
  [ -n "$VM" ] || return 0
  "$TART" stop "$VM" >/dev/null 2>&1 || true
  [ -z "$VM_PID" ] || { kill "$VM_PID" 2>/dev/null || true; wait "$VM_PID" 2>/dev/null || true; }
  "$TART" delete "$VM" >/dev/null 2>&1 || echo "install-tests-vm.sh: could not delete $VM" >&2
  VM="" VM_PID=""
}
cleanup() {
  drop_machine
  [ -z "$TREE" ] || git -C "$ROOT" worktree remove --force "$TREE" >/dev/null 2>&1 || true
  [ -z "$WORK" ] || rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

is_newer() {
  awk -v new="$1" -v old="$2" 'BEGIN {
    split(new, a, "."); split(old, b, ".")
    for (i = 1; i <= 4; i++) if (a[i] + 0 != b[i] + 0) exit !(a[i] + 0 > b[i] + 0)
    exit 1
  }'
}

build_branch() {
  TREE="$WORK/tree"
  git -C "$ROOT" worktree add --quiet --detach "$TREE" HEAD
  local build
  build=$(sed -n 's/.*CURRENT_PROJECT_VERSION: "\(.*\)"/\1/p' "$TREE/project.yml" | head -1)
  "$TREE/scripts/set-version.sh" "$VERSION" "$((build + 1))"
  GAS_POSTHOG_KEY=e2e-not-a-key SIGN_IDENTITY=- "$TREE/scripts/mac/package.sh" all >&2
  mkdir -p "$WORK/built"
  cp "$TREE"/dist/gas-"$VERSION".* "$WORK/built/"
}

run_journey() {
  local journey=$1 waited=0 rc=0
  VM="gas-install-$(tr 'A-Z' 'a-z' <<<"$journey")-$$"
  "$TART" clone "$BASE" "$VM" >&2 || cannot "$BASE cannot be cloned"
  "$TART" run --no-graphics --dir="gas:$WORK/share:ro" "$VM" >"$OUT/$journey-machine.log" 2>&1 &
  VM_PID=$!
  until "$TART" exec "$VM" pgrep -x Dock >/dev/null 2>&1; do
    kill -0 "$VM_PID" 2>/dev/null || cannot "the virtual machine stopped: $(tail -1 "$OUT/$journey-machine.log")"
    [ "$waited" -lt "$BOOT_TIMEOUT" ] || cannot "the virtual machine did not start in $BOOT_TIMEOUT s"
    sleep 1
    waited=$((waited + 1))
  done
  # No journey takes this long, so a stuck one ends too.
  perl -e 'alarm shift; exec @ARGV' 900 "$TART" exec "$VM" env GAS_INSTALL_TESTS=1 \
    "/Volumes/My Shared Files/gas/scripts/mac/install-tests-guest.sh" "$journey" "/Volumes/My Shared Files/gas" "$VERSION" "$OLD" \
    >"$OUT/$journey.log" 2>&1 || rc=$?
  if [ "$rc" = 0 ]; then
    echo "ok $journey"
  else
    echo "FAIL $journey: $(tail -1 "$OUT/$journey.log")"
    mkdir -p "$OUT/$journey"
    "$TART" exec "$VM" tar -cf - -C /private/tmp/gas-install-tests . 2>/dev/null | tar -xf - -C "$OUT/$journey" 2>/dev/null || true
    FAILED=1
  fi
  drop_machine
}

run() {
  local files="" run_id="" build=0 from="" only=""
  VERSION=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --build) build=1; shift ;;
      --files|--run|--version|--from|--only)
        [ $# -ge 2 ] || usage
        case "$1" in
          --files) files=$2 ;;
          --run) run_id=$2 ;;
          --version) VERSION=$2 ;;
          --from) from=$2 ;;
          --only) only=$2 ;;
        esac
        shift 2 ;;
      *) usage ;;
    esac
  done
  [ "$(( (${#files} > 0) + (${#run_id} > 0) + build ))" = 1 ] || usage
  if [ -n "$only" ]; then
    case " $JOURNEYS " in *" $only "*) JOURNEYS=$only ;; *) wrong "unknown journey '$only', one of: $JOURNEYS" ;; esac
  fi
  need_tart
  has_machine "$BASE" || cannot "no $BASE (scripts/mac/install-tests-vm.sh prepare)"

  WORK=$(mktemp -d "${TMPDIR:-/tmp}/gas-install.XXXXXX")
  mkdir -p "$OUT" "$WORK/share/old" "$WORK/share/new"
  [ -n "$from" ] || from=$(gh api "repos/$REPO/releases/latest" --jq .tag_name) || cannot "the latest release cannot be read"
  OLD=${from#v}
  [[ "$OLD" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || wrong "bad release '$from'"
  if [ "$build" = 1 ] && [ -z "$VERSION" ]; then VERSION="${OLD%.*}.$((${OLD##*.} + 1))"; fi
  [[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || wrong "--version must look like 1.0.46"
  is_newer "$VERSION" "$OLD" || wrong "$VERSION is not newer than $OLD"

  gh release download "v$OLD" --repo "$REPO" -p "gas-$OLD.pkg" -p "gas-$OLD.pkg.sha256" -D "$WORK/share/old" || cannot "gas $OLD cannot be downloaded"
  (cd "$WORK/share/old" && shasum -a 256 -c "gas-$OLD.pkg.sha256" >/dev/null) || cannot "gas $OLD does not match its checksum"
  if [ -n "$run_id" ]; then
    gh run download "$run_id" --repo "$REPO" -n mac-files -D "$WORK/run" || cannot "run $run_id has no Mac files"
    files="$WORK/run"
  elif [ "$build" = 1 ]; then
    build_branch
    files="$WORK/built"
  fi
  local name
  for name in "gas-$VERSION.pkg" "gas-$VERSION.pkg.sha256" "gas-$VERSION.dmg"; do
    [ -f "$files/$name" ] || wrong "missing $name in $files"
    cp "$files/$name" "$WORK/share/new/"
  done
  mkdir -p "$WORK/share/scripts"
  cp -R "$ROOT/scripts/e2e" "$ROOT/scripts/mac" "$WORK/share/scripts/"

  FAILED=0
  local journey
  for journey in $JOURNEYS; do run_journey "$journey"; done
  [ "$FAILED" = 0 ] || { echo "see $OUT" >&2; exit 1; }
}

case "${1:-}" in
  prepare) [ $# -eq 1 ] || usage; prepare ;;
  run) shift; run "$@" ;;
  *) usage ;;
esac
