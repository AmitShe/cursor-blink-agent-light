#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOME_BIN="${HOME}/bin"
CURSOR_DIR="${HOME}/.cursor"

echo "Installing Cursor Blink(1) Agent Light from ${ROOT}"

mkdir -p "${HOME_BIN}" "${CURSOR_DIR}/hooks" "${CURSOR_DIR}/skills/blink-agent-light" "${CURSOR_DIR}/rules"

install -m 755 "${ROOT}/bin/blink-status" "${HOME_BIN}/blink-status"
install -m 755 "${ROOT}/hooks/blink-agent-hook.sh" "${CURSOR_DIR}/hooks/blink-agent-hook.sh"
install -m 644 "${ROOT}/.cursor/skills/blink-agent-light/SKILL.md" "${CURSOR_DIR}/skills/blink-agent-light/SKILL.md"
install -m 644 "${ROOT}/.cursor/rules/blink-agent-light.mdc" "${CURSOR_DIR}/rules/blink-agent-light.mdc"

if ! echo "${PATH}" | tr ':' '\n' | grep -qx "${HOME_BIN}"; then
  if [[ -f "${HOME}/.zshrc" ]] && ! grep -q 'export PATH="$HOME/bin:$PATH"' "${HOME}/.zshrc" 2>/dev/null; then
    echo 'export PATH="$HOME/bin:$PATH"' >> "${HOME}/.zshrc"
    echo "Added ~/bin to PATH in ~/.zshrc"
  fi
fi

HOOKS_JSON="${CURSOR_DIR}/hooks.json"
if [[ ! -f "${HOOKS_JSON}" ]]; then
  cat > "${HOOKS_JSON}" <<'EOF'
{
  "version": 1,
  "hooks": {
    "preToolUse": [{ "command": "./hooks/blink-agent-hook.sh" }],
    "postToolUse": [{ "command": "./hooks/blink-agent-hook.sh" }],
    "postToolUseFailure": [{ "command": "./hooks/blink-agent-hook.sh" }],
    "subagentStart": [{ "command": "./hooks/blink-agent-hook.sh" }],
    "subagentStop": [{ "command": "./hooks/blink-agent-hook.sh" }],
    "beforeSubmitPrompt": [{ "command": "./hooks/blink-agent-hook.sh" }],
    "beforeShellExecution": [{ "command": "./hooks/blink-agent-hook.sh" }],
    "afterShellExecution": [{ "command": "./hooks/blink-agent-hook.sh" }],
    "beforeMCPExecution": [{ "command": "./hooks/blink-agent-hook.sh" }],
    "afterMCPExecution": [{ "command": "./hooks/blink-agent-hook.sh" }],
    "stop": [{ "command": "./hooks/blink-agent-hook.sh" }],
    "afterAgentResponse": [{ "command": "./hooks/blink-agent-hook.sh" }],
    "sessionEnd": [{ "command": "./hooks/blink-agent-hook.sh" }]
  }
}
EOF
  echo "Created ${HOOKS_JSON}"
else
  if grep -q 'blink-agent-hook.sh' "${HOOKS_JSON}"; then
    echo "hooks.json already references blink-agent-hook.sh — merge manually if events are missing (see config/hooks.blink-snippet.json)"
  else
    echo "WARNING: ${HOOKS_JSON} exists but has no blink hooks."
    echo "Merge entries from ${ROOT}/config/hooks.blink-snippet.json manually."
  fi
fi

echo ""
echo "Installed:"
echo "  ${HOME_BIN}/blink-status"
echo "  ${CURSOR_DIR}/hooks/blink-agent-hook.sh"
echo "  ${CURSOR_DIR}/skills/blink-agent-light/SKILL.md"
echo "  ${CURSOR_DIR}/rules/blink-agent-light.mdc"
echo ""
echo "Next steps:"
echo "  1. brew install blink1 && blink1-tool --list"
echo "  2. Paste ${ROOT}/user-rule.txt into Cursor Settings → Rules → User Rules"
echo "  3. Restart Cursor if hooks do not load"
echo "  4. Test: blink-status working && blink-status off"
