#!/usr/bin/env bash
# Drives the real app from inside (see Sources/BinMan/Dev/UISmoke.swift) against a throwaway data
# folder and a stand-in home it builds under ~/binman-e2e-*/, then checks nothing real changed.
#
#   scripts/ui-smoke.sh [OUTPUT_DIR] [--keep] [--phase main|relaunch|close-quits|game] [--binary PATH] [--steps a,b] [--from a]
#                       [--almanac 2026-11-27]
#
# --steps runs only those groups of the main phase (the names in UISmoke.mainSteps) after the welcome
# and the first scan; --from runs one and everything after it. Either runs only the main phase.
# --almanac pretends it's another day on the street (decorations on or off).
#
# Collection runs for real, into your Trash, on files the run made. They're put back by the run
# itself; anything left (a failed run) is removed here by its exact recorded Trash path, and only if
# its name is one of the fixture's own. Nothing else in the Trash is touched.
#
# Needs a logged-in GUI session (it opens windows). Exit status: 0 all passed, 1 a check failed,
# 2 something else went wrong.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="build/ui-smoke"
KEEP=0
PHASES=(main relaunch close-quits)
BIN=""
EXTRA=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --keep) KEEP=1 ;;
    --phase) PHASES=("$2"); shift ;;
    --binary) BIN="$2"; shift ;;
    --steps|--from) EXTRA+=("$1" "$2"); PHASES=(main); shift ;;
    --almanac) EXTRA+=("$1" "$2"); shift ;;
    --screen-captures) EXTRA+=("$1") ;;
    *) OUT="$1" ;;
  esac
  shift
done

if [[ -z "$BIN" ]]; then
  swift build >/dev/null
  BIN="$(swift build --show-bin-path)/BinMan"
fi
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
rm -f "$OUT"/*.png "$OUT"/report-*.txt "$OUT"/trash-record.txt

REAL="$HOME/Library/Application Support/BinMan"
sums() { (cd "$REAL" 2>/dev/null && shasum -a 256 ./*.json 2>/dev/null) || true; }
BEFORE="$(sums)"
PREFS_BEFORE="$(shasum -a 256 "$HOME/Library/Preferences/uk.co.stevenmckinnon.binman.plist" 2>/dev/null || true)"

ROOT="$(mktemp -d "$HOME/binman-e2e-XXXXXX")"
FAKE_HOME="$ROOT/home"
DATA="$OUT/data"
mkdir -p "$FAKE_HOME"
rm -rf "$DATA"
echo "ui-smoke: stand-in home $FAKE_HOME, data $DATA, snapshots $OUT"

cleanup() {
  # Anything this run left in the real Trash, by exact recorded path, fixture names only.
  if [[ -f "$OUT/trash-record.txt" ]]; then
    while IFS= read -r p; do
      [[ -z "$p" ]] && continue
      case "$p" in
        "$HOME/.Trash/"*) ;;
        *) echo "ui-smoke: not touching $p (not in the Trash)"; continue ;;
      esac
      name="$(basename "$p")"
      case "$name" in
        binman-e2e-*|cache.db*|com.example.*|stream.cache*) rm -rf -- "$p" && echo "ui-smoke: removed $p from the Trash" ;;
        *) echo "ui-smoke: not touching $p (not a fixture name)" ;;
      esac
    done < "$OUT/trash-record.txt"
  fi
  [[ $KEEP == 1 ]] || rm -rf -- "$ROOT"
}
trap cleanup EXIT

status=0
for phase in "${PHASES[@]}"; do
  echo "ui-smoke: phase $phase"
  set +e
  CHAT="--fake-chat"
  [[ "$phase" == quit-real ]] && CHAT="--real-chat"   # one short real head-office turn
  "$BIN" --data-dir "$DATA" --home "$FAKE_HOME" --ui-smoke "$OUT" --ui-smoke-phase "$phase" $CHAT ${EXTRA[@]+"${EXTRA[@]}"} \
    > "$OUT/log-$phase.txt" 2>&1 &
  pid=$!
  if [[ "$phase" == close-quits || "$phase" == quit-real ]]; then
    for _ in $(seq 1 30); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
    if kill -0 "$pid" 2>/dev/null; then
      echo "ui-smoke: close-quits FAILED: still running after its window closed"; kill "$pid"; status=1
    fi
  fi
  wait "$pid"; rc=$?
  set -e
  if [[ "$phase" == quit-real ]]; then
    sleep 1
    # The app wrote down its endpoint's socket folder and the pids of the processes whose arguments
    # named it just before it quit: the turn's claude (the folder is in its MCP config) and the
    # relay it started. If the app saw none, this check would prove nothing, so that fails too.
    # Afterwards nothing may name the folder (ps sees every process, with its whole command line),
    # and the folder itself must be gone.
    folder="$(sed -n 1p "$OUT/endpoint-quit-real.txt" 2>/dev/null || true)"
    pids="$(sed -n 2p "$OUT/endpoint-quit-real.txt" 2>/dev/null || true)"
    left=""
    if [[ -n "$folder" ]]; then
      # Plain substring matching in bash: the folder path isn't a pattern, and nothing here (this
      # shell, ps) has it in its own arguments.
      while read -r p args; do
        if [[ "$args" == *"$folder"* ]]; then left+="$p $args"$'\n'; fi
      done < <(ps -axww -o pid= -o args=)
    fi
    if [[ -z "$folder" ]]; then
      echo "ui-smoke: quit-real FAILED: the app didn't say where head office's socket was"; status=1
    elif [[ -z "$pids" ]]; then
      echo "ui-smoke: quit-real FAILED: the app saw no claude or relay naming its socket, so this check would prove nothing"; status=1
    elif [[ -n "$left" ]]; then
      echo "ui-smoke: quit-real FAILED: head office processes outlived the app:"; printf '%s' "$left"; status=1
    elif [[ -e "$folder" ]]; then
      echo "ui-smoke: quit-real FAILED: head office's socket folder outlived the app: $folder"; status=1
    else
      echo "ui-smoke: quit-real: none of $pids (claude and its relay) left running, nothing names the socket, and its folder is gone"
    fi
  fi
  tail -1 "$OUT/log-$phase.txt" || true
  if [[ $rc -ne 0 ]]; then
    echo "ui-smoke: phase $phase exited $rc (see $OUT/log-$phase.txt)"
    status=1
  fi
done

AFTER="$(sums)"
PREFS_AFTER="$(shasum -a 256 "$HOME/Library/Preferences/uk.co.stevenmckinnon.binman.plist" 2>/dev/null || true)"
if [[ "$BEFORE" != "$AFTER" || "$PREFS_BEFORE" != "$PREFS_AFTER" ]]; then
  echo "ui-smoke: REAL DATA CHANGED. This must never happen."; status=2
else
  echo "ui-smoke: real data folder and preferences untouched"
fi
if pgrep -f "BinMan --data-dir $DATA" >/dev/null; then
  echo "ui-smoke: a test instance is still running"; status=2
fi
exit $status
