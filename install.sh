#!/bin/sh
# Builds Codex Buddy, adds its hooks to Codex, and (optionally) starts it at login.
#   ./install.sh               build + hooks + launch
#   ./install.sh --login       also start it automatically when you log in
#   ./install.sh --uninstall
set -e
cd "$(dirname "$0")"
DIR="$HOME/.codex-buddy"
NAME="Codex Buddy"; EXE=CodexBuddy; ID=io.github.diegowcamorim.codexbuddy
AGENT="$HOME/Library/LaunchAgents/$ID.plist"

# Codex runs the hook from ~/.codex/hooks.json (or $CODEX_HOME/hooks.json).
# "add" puts ours in (replacing older ones of ours), "remove" takes them out; other hooks stay.
hooks() {
  python3 - "$1" "$DIR/codex-buddy-hook.sh" <<'PY'
import json, os, shutil, sys
mode, script = sys.argv[1], sys.argv[2]
codex = os.environ.get("CODEX_HOME") or os.path.expanduser("~/.codex")
if not os.path.isdir(codex):
    if mode == "remove": sys.exit(0)
    sys.exit("Codex isn't set up on this Mac (no %s). Install it and run it once first." % codex)
p = codex + "/hooks.json"
s = json.load(open(p)) if os.path.exists(p) else {}
if os.path.exists(p) and mode == "add": shutil.copy(p, p + ".codex-buddy-backup")
hooks = s.setdefault("hooks", {})
for ev in list(hooks):
    hooks[ev] = [g for g in hooks[ev] if not any("codex-buddy-hook" in h.get("command", "") for h in g.get("hooks", []))]
    if not hooks[ev]: del hooks[ev]
if mode == "add":
    for ev, st in [("SessionStart", "idle"), ("UserPromptSubmit", "working"), ("PreToolUse", "working"),
                   ("PostToolUse", "working"), ("PermissionRequest", "waiting"), ("Stop", "done"), ("SessionEnd", "end")]:
        h = {"type": "command", "command": "'%s' %s" % (script, st)}
        if ev != "SessionEnd": h["timeout"] = 5   # Codex gives SessionEnd its own short limit
        hooks.setdefault(ev, []).append({"hooks": [h]})
if not hooks: s.pop("hooks")
if s: json.dump(s, open(p, "w"), indent=2)
elif os.path.exists(p): os.remove(p)
if mode == "add": print("Codex hooks installed in", p, "- open Codex and approve them once with /hooks")
PY
}

if [ "$1" = "--uninstall" ]; then
  hooks remove
  launchctl unload "$AGENT" 2>/dev/null || true
  rm -f "$AGENT"; pkill -x "$EXE" || true
  [ -f build/installed-path ] && rm -rf "$(cat build/installed-path)" build/installed-path
  rm -rf "$DIR"
  echo "$NAME removed."
  exit 0
fi

./build.sh
APP_PATH="$(cat build/installed-path)"
mkdir -p "$DIR"
cp hooks/codex-buddy-hook.sh "$DIR/codex-buddy-hook.sh"
chmod +x "$DIR/codex-buddy-hook.sh"
hooks add

if [ "$1" = "--login" ]; then
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$ID</string>
  <key>ProgramArguments</key><array><string>$APP_PATH/Contents/MacOS/$EXE</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
PLIST
  launchctl unload "$AGENT" 2>/dev/null || true
  launchctl load "$AGENT"
  echo "$NAME will start at login."
fi

pkill -x "$EXE" 2>/dev/null || true
sleep 0.5
open "$APP_PATH"
echo "$NAME is running. Look at your Touch Bar, or the top of your screen."
