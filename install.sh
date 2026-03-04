#!/usr/bin/env bash
set -euo pipefail

# ---------------------------------------------------------------------------
# Color codes
# ---------------------------------------------------------------------------
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
RED='\033[0;31m'
RESET='\033[0m'

ok()   { echo -e "${GREEN}✓${RESET} $*"; }
warn() { echo -e "${YELLOW}●${RESET} $*"; }
err()  { echo -e "${RED}✗${RESET} $*" >&2; }

# ---------------------------------------------------------------------------
# Determine REPO_DIR
# ---------------------------------------------------------------------------
if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  REPO_DIR="$SCRIPT_DIR"
else
  # Running via curl pipe — no BASH_SOURCE available
  REPO_DIR="$HOME/Projects/wezterm-2026"
  if [[ ! -d "$REPO_DIR" ]]; then
    warn "Running from curl pipe. Cloning repo to $REPO_DIR ..."
    git clone https://github.com/Barnhardt-Enterprises-Inc/wezterm-2026.git "$REPO_DIR"
  fi
fi

# ---------------------------------------------------------------------------
# Sanity check
# ---------------------------------------------------------------------------
if [[ ! -f "$REPO_DIR/wezterm.lua" ]]; then
  err "wezterm.lua not found in $REPO_DIR — aborting."
  exit 1
fi

# ---------------------------------------------------------------------------
# If Node.js is available, delegate to bin/setup.js
# ---------------------------------------------------------------------------
if command -v node &>/dev/null; then
  exec node "$REPO_DIR/bin/setup.js"
fi

# ---------------------------------------------------------------------------
# Full bash installer (no Node.js)
# ---------------------------------------------------------------------------

# Helper: symlink with backup-and-skip logic
# Usage: make_symlink <target> <link>
make_symlink() {
  local target="$1"
  local link="$2"

  if [[ -L "$link" ]]; then
    local current_target
    current_target="$(readlink "$link")"
    if [[ "$current_target" == "$target" ]]; then
      ok "$(basename "$link") symlink already correct — skipping"
      return
    else
      warn "$(basename "$link") points elsewhere; backing up to ${link}.bak"
      mv "$link" "${link}.bak"
    fi
  elif [[ -e "$link" ]]; then
    warn "$(basename "$link") exists as a regular file; backing up to ${link}.bak"
    mv "$link" "${link}.bak"
  fi

  ln -s "$target" "$link"
  ok "Symlinked $link → $target"
}

# 1. Symlink ~/.wezterm.lua
make_symlink "$REPO_DIR/wezterm.lua" "$HOME/.wezterm.lua"

# 2. Ensure ~/.claude/ exists
mkdir -p "$HOME/.claude"
ok "~/.claude/ directory exists"

# 3. Symlink ~/.claude/statusline-command.sh
make_symlink "$REPO_DIR/claude/statusline-command.sh" "$HOME/.claude/statusline-command.sh"

# 4. Non-destructive merge into ~/.claude/settings.json
SETTINGS_FILE="$HOME/.claude/settings.json"
STATUSLINE_JSON="$REPO_DIR/claude/settings-statusline.json"
STATUSLINE_INLINE='{"statusLine":{"type":"command","command":"bash ~/.claude/statusline-command.sh"}}'

if [[ ! -f "$SETTINGS_FILE" ]]; then
  echo "$STATUSLINE_INLINE" > "$SETTINGS_FILE"
  ok "Created $SETTINGS_FILE with statusLine config"
else
  # Backup before any merge attempt
  cp "$SETTINGS_FILE" "${SETTINGS_FILE}.bak"

  MERGED=false

  # Try python3 first
  if command -v python3 &>/dev/null; then
    RESULT="$(python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    existing = json.load(f)
with open(sys.argv[2]) as f:
    new_keys = json.load(f)
if all(k in existing and existing[k] == new_keys[k] for k in new_keys):
    print('SKIP')
    sys.exit(0)
existing.update(new_keys)
with open(sys.argv[1], 'w') as f:
    json.dump(existing, f, indent=2)
print('MERGED')
" "$SETTINGS_FILE" "$STATUSLINE_JSON" 2>/dev/null || echo "ERROR")"

    case "$RESULT" in
      SKIP)   ok "~/.claude/settings.json already contains statusLine — skipping"; MERGED=true ;;
      MERGED) ok "Merged statusLine into ~/.claude/settings.json"; MERGED=true ;;
      *)      warn "python3 merge failed, trying jq..." ;;
    esac
  fi

  # Fallback: jq
  if [[ "$MERGED" == false ]] && command -v jq &>/dev/null; then
    MERGED_JSON="$(jq -s '.[0] * .[1]' "$SETTINGS_FILE" "$STATUSLINE_JSON" 2>/dev/null || echo "")"
    if [[ -n "$MERGED_JSON" ]]; then
      echo "$MERGED_JSON" > "$SETTINGS_FILE"
      ok "Merged statusLine into ~/.claude/settings.json (via jq)"
      MERGED=true
    else
      warn "jq merge failed"
    fi
  fi

  if [[ "$MERGED" == false ]]; then
    warn "Could not merge settings.json automatically (no python3 or jq). Backup at ${SETTINGS_FILE}.bak"
    warn "Please manually add: $STATUSLINE_INLINE"
  fi
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo -e "${GREEN}Installation complete!${RESET}"
echo ""
echo "  ~/.wezterm.lua            → $REPO_DIR/wezterm.lua"
echo "  ~/.claude/statusline-command.sh → $REPO_DIR/claude/statusline-command.sh"
echo "  ~/.claude/settings.json   (statusLine merged)"
echo ""
ok "All done. Restart WezTerm to apply changes."
