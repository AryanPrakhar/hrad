#!/usr/bin/env bash
# SPDX-License-Identifier: PolyForm-Small-Business-1.0.0
# Smoke tests against the real systemd user manager, under a throwaway prefix.
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
EM=$ROOT/bin/hrad
HOOK=$ROOT/plugin/hooks/hrad-hook.py
export HRAD_PREFIX=hradtest$$
export HRAD_HEADROOM_MB=0 HRAD_DEFAULT_JOB_GB=0.05
TMP=$(mktemp -d)
PASS=0; FAIL=0; PIDS=()

ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$1"; }
check() { local name=$1; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }
expect_rc() { local name=$1 want=$2; shift 2; local rc=0; "$@" >"$TMP/out" 2>"$TMP/err" || rc=$?
  if [[ $rc == "$want" ]]; then ok "$name (exit $rc)"; else bad "$name: want exit $want, got $rc: $(head -c 300 "$TMP/err")"; fi; }
wait_for() { local i; for (( i = 0; i < ${2:-50}; i++ )); do eval "$1" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
bg() { "$@" >/dev/null 2>&1 & PIDS+=($!); }

cleanup() {
  local p; for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done
  [[ $HRAD_PREFIX == hradtest* ]] && "$EM" reset --force >/dev/null 2>&1
  rm -rf "$TMP"
}
trap cleanup EXIT

hook() { printf '{"tool_name":"Bash","tool_input":{"command":%s}}' "$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$1")" | python3 "$HOOK"; }
bg_cg() { echo "/sys/fs/cgroup$(systemctl --user show -p ControlGroup --value "$HRAD_PREFIX-bg.slice")"; }
scope_of() { compgen -G "$(bg_cg)/$HRAD_PREFIX-job-$1-*.scope" | head -1; }
scope_up() { [[ -n $(scope_of "$1") ]]; }
scopes_gone() { ! compgen -G "$(bg_cg)/*.scope" >/dev/null; }

echo "hrad smoke tests, prefix $HRAD_PREFIX"
expect_rc "doctor passes" 0 "$EM" doctor

# Lock: second job exits 75 without --wait, queues with it.
bg "$EM" run --name a -- sleep 3
check "first job starts in its own scope" wait_for "scope_up a"
expect_rc "second job without --wait is refused" 75 "$EM" run -- true
start=$SECONDS
expect_rc "--wait --timeout 1 gives up with 75" 75 "$EM" run --wait --timeout 1 -- true
check "--timeout waited at least 1s" test $(( SECONDS - start )) -ge 1

# FIFO: two waiters run in arrival order, after the running job.
bg "$EM" run --wait -- sh -c "echo 1 >> $TMP/order"
sleep 0.5
bg "$EM" run --wait -- sh -c "echo 2 >> $TMP/order"
sleep 0.5
check "waiters do not start while the slot is held" test ! -e "$TMP/order"
expect_rc "non-waiting job is refused while others queue" 75 "$EM" run -- true
check "queue drains" wait_for "[[ \$(wc -l < $TMP/order 2>/dev/null) == 2 ]]" 80
check "waiters ran first-in first-out" test "$(tr '\n' ' ' < "$TMP/order")" = "1 2 "
check "all jobs finished" wait_for scopes_gone

# Caps on the job scope.
bg "$EM" run --max 0.25 --name m -- sleep 3
check "--max job starts" wait_for "scope_up m"
check "--max sets memory.max on the scope" test "$(cat "$(scope_of m)/memory.max")" = 268435456
check "--max shows as MemoryMax on the unit" test "$(systemctl --user show -p MemoryMax --value "$(basename "$(scope_of m)")")" = 268435456
check "status lists the running job" bash -c "'$EM' status | grep -q 'job-m-'"
check "slot free again" wait_for scopes_gone 50
bg "$EM" run --cpu-quota 50 --name q -- sleep 2
check "--cpu-quota job starts" wait_for "scope_up q"
check "--cpu-quota 50 sets cpu.max to 50ms per 100ms" test "$(cat "$(scope_of q)/cpu.max")" = "50000 100000"
check "--cpu-quota shows as CPUQuota on the unit" test "$(systemctl --user show -p CPUQuotaPerSecUSec --value "$(basename "$(scope_of q)")")" = 500ms
check "background slice has a low CPUWeight" test "$(systemctl --user show -p CPUWeight --value "$HRAD_PREFIX-bg.slice")" = 20
check "background slice never sets MemoryHigh" test "$(systemctl --user show -p MemoryHigh --value "$HRAD_PREFIX-bg.slice")" = infinity
check "slot free again" wait_for scopes_gone 50

# GPU lock serialises --gpu jobs even with two slots.
export HRAD_SLOTS=2
bg "$EM" run --gpu --name g -- sleep 3
check "--gpu job starts" wait_for "scope_up g"
expect_rc "second --gpu job is refused" 75 "$EM" run --gpu -- true
check "refusal names the GPU lock" grep -q GPU "$TMP/err"
expect_rc "non-GPU job uses the second slot" 0 "$EM" run -- true
bg "$EM" run --gpu --wait -- true
sleep 0.5
expect_rc "a free slot does not let a job jump a queued one" 75 "$EM" run -- true
check "refusal says jobs are queued" grep -q "queued ahead" "$TMP/err"
expect_rc "--gpu --wait runs after the first GPU job" 0 "$EM" run --gpu --wait -- true
check "first GPU job had finished by then" bash -c "[[ -z \$(compgen -G '$(bg_cg)/$HRAD_PREFIX-job-g-*.scope') ]]"
unset HRAD_SLOTS

# Disk preflight.
expect_rc "--need-disk refuses when space is short" 73 "$EM" run --need-disk 999999:/ -- touch "$TMP/disk-ran"
check "refused job did not run" test ! -e "$TMP/disk-ran"
expect_rc "--need-disk runs when space is there" 0 "$EM" run --need-disk 0.001:"$TMP" -- touch "$TMP/disk-ran"
check "allowed job ran" test -e "$TMP/disk-ran"

# Exit status, stdin, and the memory-cap kill message.
expect_rc "job exit status passes through" 3 "$EM" run -- sh -c 'exit 3'
check "stdin reaches the job" test "$(echo hello | "$EM" run -- cat)" = hello
HRAD_JOB_SWAP=0 expect_rc "job over --max is OOM-killed" 137 "$EM" run --max 0.05 -- python3 -c 'b = bytearray(300 * 1024 * 1024)'
check "cap kill is reported as such" grep -q "killed by memory cap" "$TMP/err"
check "no shell job notice on a cap kill" bash -c "! grep -q Killed '$TMP/err'"

# I/O limit needs the io controller; without it the option fails clearly.
io_delegated() { grep -qw io "/sys/fs/cgroup$(systemctl --user show -p ControlGroup --value)/cgroup.controllers"; }
# shellcheck disable=SC2016  # expands inside the job's shell
io_works() { systemd-run --user --scope --quiet --collect -p IOWeight=100 sh -c 'test -e "/sys/fs/cgroup$(cut -d: -f3 /proc/self/cgroup)/io.stat"'; }
if io_delegated && io_works; then
  bg "$EM" run --io-max 10M:/ --name io -- sleep 2
  check "--io-max job starts" wait_for "scope_up io"
  check "--io-max sets io.max" grep -q 'wbps=10000000' "$(scope_of io)/io.max"
elif io_delegated; then
  expect_rc "--io-max before re-login fails with 78" 78 "$EM" run --io-max 10M -- true
  check "the error says to log out and back in" grep -q "log out and back in" "$TMP/err"
else
  expect_rc "--io-max without the io controller fails with 78" 78 "$EM" run --io-max 10M -- true
  check "the error says how to delegate io" grep -q "Delegate=" "$TMP/err"
fi

# Guard: fake PSI files drive pause, hysteresis and resume.
psi() { printf 'some avg10=%s avg60=0.00 avg300=0.00 total=0\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n' "$2" > "$TMP/psi/$1"; }
mkdir -p "$TMP/psi"; psi memory 0.00; psi cpu 0.00; psi io 0.00
frozen() { [[ $(cat "$(bg_cg)/cgroup.freeze" 2>/dev/null) == 1 ]]; }
export HRAD_PSI_SOURCE=$TMP/psi HRAD_PAUSE_MB=0 HRAD_RESUME_MB=0 HRAD_GUARD_INTERVAL=0.2 HRAD_MIN_PAUSE_S=0
export HRAD_PAUSE_CPU_PSI=50 HRAD_RESUME_CPU_PSI=10 HRAD_PAUSE_IO_PSI=40 HRAD_RESUME_IO_PSI=5
"$EM" guard >"$TMP/guard.log" 2>&1 & GUARD_PID=$!; PIDS+=("$GUARD_PID")
sleep 0.6
check "guard leaves jobs running at low pressure" bash -c "! [[ \$(cat '$(bg_cg)/cgroup.freeze') == 1 ]]"
psi memory 20.00
check "memory PSI over threshold pauses" wait_for frozen 30
check "status reports PAUSED" bash -c "'$EM' status | grep -q PAUSED"
psi memory 5.00; sleep 0.8
check "PSI between thresholds keeps it paused (hysteresis)" frozen
psi memory 0.50
check "PSI under resume threshold resumes" wait_for "! frozen" 30
psi cpu 70.00
check "cpu PSI over threshold pauses" wait_for frozen 30
psi cpu 0.00
check "cpu PSI back down resumes" wait_for "! frozen" 30
psi io 60.00
check "io PSI over threshold pauses" wait_for frozen 30
kill "$GUARD_PID"; wait "$GUARD_PID" 2>/dev/null
check "stopping the guard resumes jobs" wait_for "! frozen" 30
"$EM" guard start >/dev/null 2>&1
check "guard service pauses" wait_for frozen 50
systemctl --user kill -s KILL "$HRAD_PREFIX-guard.service"
check "a SIGKILLed guard still unfreezes (ExecStopPost)" wait_for "! frozen" 50
"$EM" guard stop >/dev/null 2>&1
# Memory PSI off (0): a high memory reading must not hold jobs paused.
export HRAD_PAUSE_MEM_PSI=0; psi memory 5.00; psi cpu 70.00; psi io 0.00
"$EM" guard >"$TMP/guard2.log" 2>&1 & GUARD_PID=$!; PIDS+=("$GUARD_PID")
check "cpu PSI pauses with memory PSI off" wait_for frozen 30
psi cpu 0.00
check "memory PSI off does not block resume" wait_for "! frozen" 30
kill "$GUARD_PID"; wait "$GUARD_PID" 2>/dev/null
unset HRAD_PSI_SOURCE HRAD_PAUSE_MB HRAD_RESUME_MB HRAD_PAUSE_CPU_PSI HRAD_PAUSE_IO_PSI HRAD_PAUSE_MEM_PSI

# Kdenlive preset: foreground slice, MLT threads, arguments passed through.
mkdir -p "$TMP/fakebin"
cat > "$TMP/fakebin/kdenlive" <<'SH'
#!/bin/sh
echo "$MLT_AVFORMAT_THREADS $(cat /proc/self/cgroup) $*"
SH
chmod +x "$TMP/fakebin/kdenlive"
kout=$(PATH=$TMP/fakebin:$PATH "$EM" kdenlive project.kdenlive)
check "hrad kdenlive sets MLT_AVFORMAT_THREADS=2" test "${kout%% *}" = 2
check "hrad kdenlive runs in the foreground slice" grep -q "/$HRAD_PREFIX-fg.slice/" <<<"$kout"
check "hrad kdenlive passes the project file" grep -q "project.kdenlive$" <<<"$kout"

# Review regressions: reset, settings, slice-cap admission, io path, installer.
"$EM" app -- sleep 20 >/dev/null 2>&1 & APP_PID=$!; PIDS+=("$APP_PID")
check "app starts in the foreground slice" wait_for "compgen -G '/sys/fs/cgroup$(systemctl --user show -p ControlGroup --value "$HRAD_PREFIX-fg.slice")/*.scope' >/dev/null" 50
expect_rc "reset refuses while an app runs in the foreground slice" 75 "$EM" reset
check "the app survived reset" kill -0 "$APP_PID"
kill "$APP_PID" 2>/dev/null; wait "$APP_PID" 2>/dev/null
expect_rc "guard rejects a non-numeric threshold" 78 env HRAD_PAUSE_MB=3G "$EM" guard
expect_rc "run rejects a non-numeric headroom" 78 env HRAD_HEADROOM_MB=lots "$EM" run -- true
expect_rc "--max above the slice cap is admitted at the cap" 0 env HRAD_BG_MAX=256M "$EM" run --max 64 -- true
check "it says the job gets the slice cap" grep -q "above the background slice cap" "$TMP/err"
expect_rc "--io-max with a missing path is a usage error" 64 "$EM" run --io-max 10M:/nonexistent-hrad-path -- true
expect_rc "--io-max on tmpfs is a usage error" 64 "$EM" run --io-max 10M:/dev/shm -- true
mkdir -p "$TMP/decoy/bin" "$TMP/dest"
printf '#!/bin/sh\necho decoy\n' > "$TMP/decoy/bin/hrad"
(cd "$TMP/decoy" && PREFIX=$TMP/dest HRAD_SRC=file:///nonexistent-hrad bash < "$ROOT/install.sh") >/dev/null 2>&1
check "piped installer ignores bin/hrad in the current directory" test ! -e "$TMP/dest/bin/hrad"
check "hook allows command -v ffmpeg" test -z "$(hook 'command -v ffmpeg')"

# Preflight and configuration errors.
expect_rc "no user session gives a clear error" 69 env -u DBUS_SESSION_BUS_ADDRESS XDG_RUNTIME_DIR=/nonexistent "$EM" run -- true
check "the error names the user session" grep -q "systemd user session" "$TMP/err"
expect_rc "invalid prefix is rejected" 78 env HRAD_PREFIX='bad prefix' "$EM" status
expect_rc "unknown option is a usage error" 64 "$EM" run --bogus -- true

# Hook: blocks unwrapped ffmpeg, allows ffprobe and wrapped jobs.
out=$(hook 'ffmpeg -i in.mp4 -c:v libx264 out.mp4')
check "hook denies unwrapped ffmpeg" grep -q '"permissionDecision": "deny"' <<<"$out"
check "hook suggests the wrapped command" grep -q 'hrad run --wait -- ffmpeg -i in.mp4' <<<"$out"
check "hook allows ffprobe" test -z "$(hook 'ffprobe -v error -show_streams in.mp4')"
check "hook allows a wrapped ffmpeg" test -z "$(hook 'hrad run --wait --max 2 -- ffmpeg -i in.mp4 out.mp4')"
check "hook allows ffmpeg -version" test -z "$(hook 'ffmpeg -version')"
check "hook allows ffmpeg mentioned in a string" test -z "$(hook 'echo "ffmpeg -i a b"')"
check "hook denies ffmpeg after cd &&" grep -q deny <<<"$(hook 'cd clips && ffmpeg -i a b')"
check "hook denies ffmpeg via xargs" grep -q deny <<<"$(hook 'ls *.mov | xargs -I{} ffmpeg -i {} {}.mp4')"
check "hook denies ffmpeg inside bash -c" grep -q deny <<<"$(hook "bash -c 'ffmpeg -i a b'")"
check "hook adds --gpu for vaapi" grep -q 'run --wait --gpu' <<<"$(hook 'ffmpeg -vaapi_device /dev/dri/renderD128 -i a -c:v h264_vaapi b')"
check "hook ignores other tools" test -z "$(echo '{"tool_name":"Read","tool_input":{"file_path":"ffmpeg"}}' | python3 "$HOOK")"
check "HRAD_HOOK=off disables the hook" test -z "$(HRAD_HOOK=off hook 'ffmpeg -i a b')"
check "hook denies a melt render" grep -q deny <<<"$(hook 'melt render.mlt')"
check "hook denies blender -b" grep -q deny <<<"$(hook 'blender -b scene.blend -a')"
check "hook allows blender with a GUI" test -z "$(hook 'blender scene.blend')"
check "hook denies whisper-ctranslate2" grep -q deny <<<"$(hook 'whisper-ctranslate2 talk.wav --model small')"
check "hook allows mediainfo" test -z "$(hook 'mediainfo in.mov')"

echo
echo "$PASS passed, $FAIL failed"
(( FAIL == 0 ))
