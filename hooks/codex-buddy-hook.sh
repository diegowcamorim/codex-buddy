#!/bin/sh
# Codex Buddy hook: records what each Codex session is doing.
# Usage (from Codex's hooks in ~/.codex/hooks.json): codex-buddy-hook.sh idle|working|waiting|done|end
# Writes ~/.codex-buddy/sessions/<session_id> as: state since workStart updated tool
# Must stay silent on stdout (UserPromptSubmit output would be added to the prompt).

state="$1"
base="$HOME/.codex-buddy"
dir="$base/sessions"
mkdir -p "$dir" 2>/dev/null

input=$(cat)
field() { printf '%s' "$input" | plutil -extract "$1" raw -o - - 2>/dev/null || true; }
sid=$(field session_id)
case "$sid" in *"Could not extract"*) sid="" ;; esac
tool=$(field tool_name)
case "$tool" in *"Could not extract"*) tool="" ;; esac
tool=$(printf '%s' "$tool" | tr -cd 'A-Za-z0-9_.-')
[ -z "$sid" ] && sid=default
sid=$(printf '%s' "$sid" | tr -cd 'A-Za-z0-9_-')
f="$dir/$sid"

# Debugging: `mkdir ~/.codex-buddy/debug` keeps what Codex sends (it includes your prompts).
[ -d "$base/debug" ] && printf '%s\n' "$input" >> "$base/debug/codex.jsonl"

# Milestones for the "done" celebration: a successful git push / git commit / test run.
# PostToolUse only fires when the tool succeeded (failures go to PostToolUseFailure).
if [ "$tool" = "Bash" ] && [ "$(field hook_event_name)" = "PostToolUse" ]; then
  cmd=$(field tool_input.command)
  kind=""
  case "$cmd" in
    *"git push"*) kind=push ;;
    *"git commit"*) kind=commit ;;
    *"npm test"*|*"npm run test"*|*"pnpm test"*|*"pnpm run test"*|*"yarn test"*|*"bun test"*|*pytest*|*"go test"*|*"cargo test"*|*"swift test"*|*vitest*|*jest*|*"xcodebuild test"*|*rspec*|*phpunit*|*"mix test"*|*"dotnet test"*) kind=tests ;;
  esac
  if [ -n "$kind" ]; then
    mkdir -p "$base/events" 2>/dev/null
    printf '%s %s\n' "$kind" "$(date +%s)" >> "$base/events/$sid"
  fi
fi

# Remember where this session's transcript lives (the app reads model + token usage from it).
meta="$base/meta"
transcript=$(field transcript_path); case "$transcript" in *"Could not extract"*) transcript="" ;; esac
cwd=$(field cwd); case "$cwd" in *"Could not extract"*) cwd="" ;; esac
# Not every event names the transcript: keep the one already known.
[ -z "$transcript" ] && [ -f "$meta/$sid" ] && transcript=$(sed -n 1p "$meta/$sid")
if { [ -n "$transcript" ] || [ -n "$cwd" ]; } && [ "$state" != "end" ]; then
  mkdir -p "$meta" 2>/dev/null
  # Lines 3-4: the app hosting this session (so tapping the bar can bring it forward).
  # Worked out once per session: bundle id the app passed down, and our ancestor pids.
  app=""; chain=""
  if [ -f "$meta/$sid" ]; then
    app=$(sed -n 3p "$meta/$sid"); chain=$(sed -n 4p "$meta/$sid")
  fi
  if [ -z "$chain" ]; then
    app=$(printf '%s' "${__CFBundleIdentifier:-}" | tr -cd 'A-Za-z0-9._-')
    p=$PPID; i=0
    while [ -n "$p" ] && [ "$p" -gt 1 ] 2>/dev/null && [ $i -lt 15 ]; do
      chain="$chain $p"
      p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
      i=$((i + 1))
    done
    chain=${chain# }
  fi
  # Lines 5-6: project and git branch. Read here because this runs inside the terminal or editor, which
  # already have access to the folder; the app reading it could bring up a macOS permission prompt.
  project=${cwd##*/}; branch=""
  if [ -n "$cwd" ]; then
    { read -r top; read -r common; read -r ref; } <<GIT
$(unset GIT_DIR GIT_WORK_TREE; git -C "$cwd" rev-parse --show-toplevel --git-common-dir --symbolic-full-name HEAD 2>/dev/null)
GIT
    case "$top" in /*) project=${top##*/} ;; esac
    case "$common" in /*/.git) common=${common%/.git}; project=${common##*/} ;; esac   # worktree: name the main repository
    case "$ref" in refs/heads/*) branch=${ref#refs/heads/} ;; esac                     # otherwise not on a branch
  fi
  printf '%s\n%s\n%s\n%s\n%s\n%s\n' "$transcript" "$cwd" "$app" "$chain" "$project" "$branch" > "$meta/$sid"
fi

if [ "$state" = "end" ]; then
  rm -f "$f" "$meta/$sid" "$base/events/$sid"
  exit 0
fi

now=$(date +%s)
pstate=""; psince=$now; pwork=$now
if [ -f "$f" ]; then
  read -r pstate psince pwork _rest < "$f"
fi

since=$now; work=$now
case "$state" in
  working)
    if [ "$pstate" = "working" ] || [ "$pstate" = "waiting" ]; then work=$pwork; fi
    [ "$pstate" = "working" ] && since=$psince
    ;;
  waiting|done)
    if [ "$pstate" = "working" ] || [ "$pstate" = "waiting" ]; then work=$pwork; fi
    [ "$pstate" = "$state" ] && since=$psince
    ;;
esac

printf '%s %s %s %s %s\n' "$state" "$since" "$work" "$now" "$tool" > "$f.tmp" && mv -f "$f.tmp" "$f"
exit 0
