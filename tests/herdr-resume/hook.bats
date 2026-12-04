HOOK="$BATS_TEST_DIRNAME/../../plugins/herdr-resume/scripts/herdr-claude-resume.sh"
SID=0d6f3c4e-8a1b-4c2d-9e3f-5a6b7c8d9e0f

setup() {
  export OSC7577_TOKEN=test-token
  export HERDR_RESUME_DEVICE="$BATS_TEST_TMPDIR/device"
  unset HC_TERMINAL_ID
  BIN="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$BIN"
  # A process named claude for the hook to find above it: a copy of sh under that name.
  cp "$(command -v sh)" "$BIN/claude"
  printf '#!/bin/sh\necho "$@" >>"%s/hc-calls"\n' "$BATS_TEST_TMPDIR" >"$BIN/hc"
  chmod +x "$BIN/hc"
  export PATH="$BIN:$PATH"
}

# Runs the hook under the fake claude and saves its pid; the trailing `:` keeps claude from exec'ing into it.
under_claude() {
  printf '%s' "$1" | "$BIN/claude" -c 'echo $$ >"$1"; "$0"; :' "$HOOK" "$BATS_TEST_TMPDIR/claude-pid"
}

input() {
  printf '{"session_id":"%s","cwd":"%s","hook_event_name":"SessionStart","source":"startup"}' "$SID" "${1:-/work/project}"
}

field() {
  sed -e 's/^.*\]7577;//' -e 's/\\$//' "$HERDR_RESUME_DEVICE" | tr -d '\033' | tr ':' '\n' | sed -n "s/^$1=//p"
}

decode() {
  printf '%s' "$1" | base64 -d 2>/dev/null || printf '%s' "$1" | base64 -D
}

sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; }

@test "the mac formula matches herdr-core's published test report" {
  body="pid=74877:time=1795543200:argv=bGF6eWdpdA==:cwd=L2hvbWUvdXNlci9zcmMvcHJvamVjdA=="
  mac=$(printf '%s:%s' "$body" dummy-token-replace-me | sha256)
  [ "${mac%% *}" = 35cb909805c380336efd3689a125acc774a9dec8422a1d21492ebec06ca758e1 ]
}

@test "writes a signed report to resume the session" {
  run under_claude "$(input)"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  frame=$(cat "$HERDR_RESUME_DEVICE")
  [[ "$frame" == $'\033]7577;pid='*$'\033\\' ]]

  body=$(sed -e 's/^.*\]7577;//' -e 's/:mac=.*$//' "$HERDR_RESUME_DEVICE")
  expected=$(printf '%s:%s' "$body" test-token | sha256)
  [ "$(field mac)" = "${expected%% *}" ]

  [ "$(field pid)" = "$(cat "$BATS_TEST_TMPDIR/claude-pid")" ]
  now=$(date +%s); time=$(field time)
  [ $((now - time)) -le 5 ] && [ $((time - now)) -le 5 ]

  argv=$(field argv)
  [ "$(decode "${argv%%,*}")" = "$BIN/claude" ]
  rest=${argv#*,}
  [ "$(decode "${rest%%,*}")" = --resume ]
  [ "$(decode "${rest#*,}")" = "$SID" ]
  [ "$(decode "$(field cwd)")" = /work/project ]
}

@test "labels the herdr terminal with the session" {
  export HC_TERMINAL_ID=t7
  under_claude "$(input)"
  [ "$(cat "$BATS_TEST_TMPDIR/hc-calls")" = "label t7 claude.session=$SID" ]
}

@test "a JSON-escaped cwd falls back to the hook's directory" {
  mkdir -p "$BATS_TEST_TMPDIR/here"
  cd "$BATS_TEST_TMPDIR/here"
  under_claude "$(input '/work/a\"b')"
  [ "$(decode "$(field cwd)")" = "$(pwd -P)" ]
}

@test "does nothing outside herdr-core" {
  unset OSC7577_TOKEN
  run under_claude "$(input)"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  [ ! -e "$HERDR_RESUME_DEVICE" ]
}

@test "does nothing for a subagent" {
  run under_claude "{\"session_id\":\"$SID\",\"agent_id\":\"a1\",\"cwd\":\"/work\"}"
  [ "$status" -eq 0 ]
  [ ! -e "$HERDR_RESUME_DEVICE" ]
}

@test "does nothing for a malformed session id" {
  run under_claude '{"session_id":"x$(id)","cwd":"/work"}'
  [ "$status" -eq 0 ]
  [ ! -e "$HERDR_RESUME_DEVICE" ]
}

@test "does nothing without a claude process above it" {
  # Orphaned, so no claude that runs the test suite is above the hook either.
  done="$BATS_TEST_TMPDIR/done"
  sh -c '(printf "%s" "$1" | "$0"; touch "$2") &' "$HOOK" "$(input)" "$done"
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -e "$done" ] && break; sleep 0.5; done
  [ -e "$done" ]
  [ ! -e "$HERDR_RESUME_DEVICE" ]
}
