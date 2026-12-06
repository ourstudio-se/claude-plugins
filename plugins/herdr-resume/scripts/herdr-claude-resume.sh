#!/bin/sh
# SessionStart hook: tells herdr-core to bring this session back with
# `claude --resume <id>` if its terminal is lost to a reboot or crash.
# Does nothing outside herdr-core terminals.
#
# Protocol (OSC 7577), as herdr-core's crates/herdr-core/src/resume/protocol.rs reads it:
#   ESC ] 7577 ; pid=P:time=T:argv=B64,B64,...:cwd=B64:mac=HEX ESC \
#   mac = sha256("<everything before :mac>:" + OSC7577_TOKEN), time within 60 s.
# The report must appear in the terminal's output, sent for a process (claude)
# that descends from the terminal's first process. Claude hooks have no usable
# /dev/tty, so it is written to claude's own tty device.
#
# Every path exits 0 so Claude always starts. The token is never printed.
# HERDR_RESUME_DEVICE overrides the device written to (tests, debugging).

[ -n "${OSC7577_TOKEN:-}" ] || exit 0

# Windows (Claude Code runs hooks with Git Bash): ps cannot see claude.exe and
# there is no tty device, so herdr-claude-resume.ps1 does the work.
case $(uname -s 2>/dev/null) in
  MINGW* | MSYS* | CYGWIN*)
    command -v powershell.exe >/dev/null 2>&1 || exit 0
    ps1=$(cygpath -w "$(dirname "$0")/herdr-claude-resume.ps1" 2>/dev/null) || exit 0
    powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1" >/dev/null 2>&1
    exit 0
    ;;
esac

input=$(cat) || exit 0
case $input in *'"agent_id"'*) exit 0 ;; esac
sid=$(printf '%s' "$input" | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([0-9A-Fa-f-]*\)".*/\1/p')
case $sid in '' | *[!0-9a-fA-F-]*) exit 0 ;; esac
# A cwd with quotes or backslashes is JSON-escaped; fall back to the hook's own directory then.
cwd=$(printf '%s' "$input" | sed -n 's/.*"cwd"[[:space:]]*:[[:space:]]*"\([^"\\]*\)".*/\1/p')
case $cwd in /*) ;; *) cwd=$(pwd -P) ;; esac

owner= pid=$PPID i=0
while [ "$i" -lt 16 ] && [ "${pid:-0}" -gt 1 ]; do
  name=$(ps -o comm= -p "$pid" 2>/dev/null) || break
  if [ "${name##*/}" = claude ]; then owner=$pid; break; fi
  pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
  i=$((i + 1))
done
[ -n "$owner" ] || exit 0

if [ -n "${HERDR_RESUME_DEVICE:-}" ]; then
  dev=$HERDR_RESUME_DEVICE
else
  tty=$(ps -o tty= -p "$owner" 2>/dev/null | tr -d ' ')
  case $tty in '' | '?' | '??' | -) exit 0 ;; esac
  dev=/dev/$tty
  [ -w "$dev" ] || exit 0
fi

bin=$(command -v claude 2>/dev/null)
case $bin in /*) ;; *) bin=claude ;; esac

b64() { printf '%s' "$1" | base64 | tr -d '\r\n'; }
sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; }

body="pid=$owner:time=$(date +%s):argv=$(b64 "$bin"),$(b64 --resume),$(b64 "$sid"):cwd=$(b64 "$cwd")"
mac=$(printf '%s:%s' "$body" "$OSC7577_TOKEN" | sha256) || exit 0
printf '\033]7577;%s:mac=%s\033\\' "$body" "${mac%% *}" >>"$dev" 2>/dev/null || exit 0

[ -n "${HC_TERMINAL_ID:-}" ] && hc label "$HC_TERMINAL_ID" "claude.session=$sid" >/dev/null 2>&1
exit 0
