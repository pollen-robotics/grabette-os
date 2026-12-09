#!/bin/sh
# Behavioural tests for stage-gripette/00-gripette/files/gripette-mode,
# runnable on any host in a second — no image build, no ARM, no device.
# verify-image.sh additionally checks the script and units land in the image.
#
# /etc is relocated under a temp ROOT and `systemctl` is a fake on PATH that
# records its arguments, so this machine's systemd is never touched.
set -u
SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/stage-gripette/00-gripette/files/gripette-mode"
FAIL=0

setup() { # setup [env file content]
    ROOT="$(mktemp -d)"
    BIN="$ROOT/bin"
    CALLS="$ROOT/systemctl-calls"
    mkdir -p "$ROOT/etc/gripette" "$BIN"
    printf '%s' "${1-}" > "$ROOT/etc/gripette/env"
    : > "$CALLS"
    cat > "$BIN/systemctl" <<FAKE
#!/bin/sh
echo "\$*" >> "$CALLS"
FAKE
    chmod +x "$BIN/systemctl"
}

run() { ROOT="$ROOT" PATH="$BIN:$PATH" sh "$SCRIPT" "$@" 2>/dev/null; }

ck() { # ck <label> <expected> <actual>
    if [ "$2" = "$3" ]; then echo "PASS: $1"
    else echo "FAIL: $1 — expected [$2], got [$3]"; FAIL=1; fi
}

echo "=== no GRIPETTE_MODE: server, the historical behaviour ==="
setup "GRIPPER_HAND=right
"
ck "query" "server" "$(run)"
run apply
ck "apply starts gripette.service" "start --no-block gripette.service" "$(cat "$CALLS")"

echo "=== persisted webcam ==="
setup "GRIPPER_HAND=right
GRIPETTE_MODE=webcam
"
ck "query" "webcam" "$(run)"
run apply
ck "apply starts the webcam target" "start --no-block gripette-webcam.target" "$(cat "$CALLS")"

echo "=== unknown value falls back to server ==="
setup "GRIPETTE_MODE=bogus
"
ck "query" "server" "$(run)"

echo "=== switching rewrites the line in place, keeps the rest ==="
setup "GRIPPER_HAND=left
GRIPETTE_MODE=server
GRIPPER_MOTOR1_OFFSET=0.12
"
run webcam >/dev/null
ck "systemctl start (blocking)" "start gripette-webcam.target" "$(cat "$CALLS")"
ck "single GRIPETTE_MODE line" "1" "$(grep -c '^GRIPETTE_MODE=' "$ROOT/etc/gripette/env")"
ck "persisted" "webcam" "$(run)"
ck "hand kept" "GRIPPER_HAND=left" "$(sed -n 1p "$ROOT/etc/gripette/env")"
ck "offset kept" "GRIPPER_MOTOR1_OFFSET=0.12" "$(sed -n 3p "$ROOT/etc/gripette/env")"
run server >/dev/null
ck "back to server" "server" "$(run)"

echo "=== switching appends the line when absent ==="
setup "GRIPPER_HAND=right
"
run webcam >/dev/null
ck "appended" "GRIPETTE_MODE=webcam" "$(tail -n 1 "$ROOT/etc/gripette/env")"
setup "GRIPPER_HAND=right"   # no trailing newline
run webcam >/dev/null
ck "own line despite missing newline" "GRIPETTE_MODE=webcam" "$(tail -n 1 "$ROOT/etc/gripette/env")"
ck "previous line intact" "GRIPPER_HAND=right" "$(sed -n 1p "$ROOT/etc/gripette/env")"
setup ""                     # empty file
run webcam >/dev/null
ck "empty file" "GRIPETTE_MODE=webcam" "$(cat "$ROOT/etc/gripette/env")"

echo "=== bad argument: usage, exit 2, nothing started ==="
setup ""
run webcm
ck "exit status" "2" "$?"
ck "no systemctl call" "" "$(cat "$CALLS")"

[ "$FAIL" = 0 ] && echo "ALL PASS" || echo "FAILURES"
exit "$FAIL"
