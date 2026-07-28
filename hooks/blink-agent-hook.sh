#!/usr/bin/env bash
# Cursor hook adapter for Blink(1). Never fail Cursor if the light is unavailable.

set +e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BLINK_STATUS="${BLINK_STATUS:-/Users/amit.sheffer/bin/blink-status}"
BLINK1_TOOL="${BLINK1_TOOL:-/opt/homebrew/bin/blink1-tool}"
LOG_FILE="${BLINK_HOOK_LOG:-$SCRIPT_DIR/blink-agent-hook.log}"

export BLINK1_TOOL

EVENT_JSON="$(cat 2>/dev/null || true)"
read -r EVENT_NAME TOOL_NAME SHELL_CMD <<<"$(printf '%s' "$EVENT_JSON" | /usr/bin/python3 -c '
import sys, json
try:
    data = json.load(sys.stdin)
    cmd = data.get("command") or ""
    if not cmd:
        tool_input = data.get("tool_input") or {}
        if isinstance(tool_input, dict):
            cmd = tool_input.get("command") or ""
    print(data.get("hook_event_name", ""), data.get("tool_name", ""), cmd.replace("\n", " ")[:200])
except Exception:
    print("", "", "")
' 2>/dev/null || echo 'unknown   ')"

is_blink_status_cmd() {
  case "$SHELL_CMD $TOOL_NAME" in
    *blink-status*) return 0 ;;
  esac
  return 1
}

is_blink_question_cmd() {
  case "$SHELL_CMD" in
    *blink-status*question*|*blink-status*askquestion*|*blink-status*prompt*|*blink-status*ask*)
      return 0
      ;;
  esac
  return 1
}

blink_status_state_from_cmd() {
  case "$SHELL_CMD" in
    *blink-status*question*|*blink-status*askquestion*|*blink-status*prompt*|*blink-status*ask*)
      echo "question"
      ;;
    *blink-status*waiting*|*blink-status*approval*)
      echo "waiting"
      ;;
    *blink-status*attention*|*blink-status*blocked*)
      echo "attention"
      ;;
    *blink-status*testing*|*blink-status*test*)
      echo "testing"
      ;;
    *blink-status*terminal*|*blink-status*shell*)
      echo "terminal"
      ;;
    *blink-status*finished*|*blink-status*done*|*blink-status*success*)
      echo "finished"
      ;;
    *blink-status*error*|*blink-status*failed*)
      echo "error"
      ;;
    *blink-status*off*|*blink-status*idle*|*blink-status*reset*)
      echo "off"
      ;;
    *blink-status*working*|*blink-status*start*|*blink-status*running*)
      echo "working"
      ;;
    *blink-status*)
      echo "working"
      ;;
    *)
      echo ""
      ;;
  esac
}

state=""

case "$EVENT_NAME" in
  beforeSubmitPrompt)
    state="working"
    ;;
  preToolUse)
    case "$TOOL_NAME" in
      Read|Write|StrReplace|Glob|Grep|SemanticSearch|Delete|EditNotebook) ;;
      Shell|Bash)
        if is_blink_status_cmd; then
          state="$(blink_status_state_from_cmd)"
        else
          state="waiting"
        fi
        ;;
      *) state="waiting" ;;
    esac
    ;;
  postToolUse)
    case "$TOOL_NAME" in
      Shell|Bash)
        if is_blink_status_cmd; then
          :
        else
          state="working"
        fi
        ;;
    esac
    ;;
  postToolUseFailure)
    if is_blink_status_cmd; then
      :
    else
      state="error"
    fi
    ;;
  subagentStart)
    state="terminal"
    ;;
  subagentStop)
    state="working"
    ;;
  beforeShellExecution)
    if is_blink_status_cmd; then
      state="$(blink_status_state_from_cmd)"
    else
      state="terminal"
    fi
    ;;
  afterShellExecution)
    if is_blink_status_cmd; then
      :
    else
      state="working"
    fi
    ;;
  beforeMCPExecution)
    state="attention"
    ;;
  afterMCPExecution)
    state="working"
    ;;
  stop|afterAgentResponse)
    state="finished"
    ;;
  sessionEnd)
    state="finished"
    ;;
esac

printf '%s event=%s tool=%s cmd=%s state=%s\n' "$(date '+%Y-%m-%dT%H:%M:%S')" "${EVENT_NAME:-unknown}" "${TOOL_NAME:-}" "${SHELL_CMD:-}" "${state:-skip}" >>"$LOG_FILE" 2>/dev/null

if [ -z "$state" ]; then
  exit 0
fi

"$BLINK_STATUS" "$state" >/dev/null 2>&1
exit 0
