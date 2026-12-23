#!/bin/sh
# Checks the hook script and the installer's hooks.json step (with a throwaway HOME), then the app's parsers.
# Run after ./build.sh.
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $1"; exit 1; }
hook() { HOME="$T" sh hooks/codex-buddy-hook.sh "$@"; }
B="$T/.codex-buddy"

# The session's transcript and folder are remembered.
echo '{"session_id":"s2","transcript_path":"/tmp/r.jsonl","cwd":"/tmp","hook_event_name":"SessionStart"}' | hook idle
[ "$(sed -n 2p "$B/meta/s2")" = /tmp ] || fail "cwd line"

# A tool call: state and tool recorded; a successful git push is a milestone. No transcript in this
# event, so the one already known is kept.
echo '{"session_id":"s2","cwd":"/tmp","tool_name":"Bash","hook_event_name":"PostToolUse","tool_input":{"command":"git push origin main"}}' | hook working
[ "$(sed -n 1p "$B/meta/s2")" = /tmp/r.jsonl ] || fail "transcript kept"
read -r state _ _ _ tool < "$B/sessions/s2"
[ "$state $tool" = "working Bash" ] || fail "session file"
grep -q '^push ' "$B/events/s2" || fail "push milestone"
echo '{"session_id":"s2","hook_event_name":"PermissionRequest"}' | hook waiting
read -r state _ < "$B/sessions/s2"; [ "$state" = waiting ] || fail "waiting"

# End removes the session.
echo '{"session_id":"s2"}' | hook end
[ ! -e "$B/sessions/s2" ] && [ ! -e "$B/meta/s2" ] || fail "end removes the session"

# The installer adds our hooks to hooks.json once and keeps the ones already there; removing takes out only ours.
mkdir "$T/codex" && echo '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}' > "$T/codex/hooks.json"
sed -n '/^hooks() {/,/^}/p' install.sh > "$T/fn.sh"
installer() { DIR="$T/dir" CODEX_HOME="$T/codex" sh -c ". '$T/fn.sh'; hooks $1" >/dev/null; }
installer add; installer add
[ "$(grep -c codex-buddy-hook "$T/codex/hooks.json")" = 7 ] || fail "seven hooks, added once"
installer remove
grep -q 'say done' "$T/codex/hooks.json" && ! grep -q codex-buddy-hook "$T/codex/hooks.json" || fail "remove keeps other hooks"
echo "hook ok"

"build/Codex Buddy.app/Contents/MacOS/CodexBuddy" --check
