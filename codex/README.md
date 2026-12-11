# Codex Blink(1) Agent Light

USB status light for Codex Desktop, using the same `blink-status` command as the Cursor integration. The Codex bridge runs as a per-user macOS LaunchAgent, reads local Codex state, and controls the USB device without a network server.

## Install

From the repository root:

```sh
brew install blink1
blink1-tool --list
python3 codex/install.py --install-progress-instructions
```

The first connected Blink(1) is used by default. Select one explicitly with `--serial SERIAL`. Intel Homebrew users can pass `--tool /usr/local/bin/blink1-tool`.

The installer can also run from this standalone package as `python3 install.py`. It backs up replaced files and retries briefly while launchd shuts down the previous process.

## Progress updates in chat

`--install-progress-instructions` merges [progress-instructions.md](progress-instructions.md) into `~/.codex/AGENTS.md`, preserving other instructions and backing up an existing file. Repeating the installation updates the managed block without duplicating it. Omit the flag to install only the background service.

Codex chats that load these instructions provide separate progress updates such as:

> שינוי סטטוס נורה ל־🔵 מריץ בדיקות

The agent emits updates at meaningful phase changes rather than every brief tool transition. Already-running chats may need a new session to load changed global instructions. The built-in activity summary (for example, “Edited a file, ran commands”) is unchanged. The background service cannot inject messages into a chat; the instructions govern the agent's commentary. A progress line describes that chat's phase, not an acknowledgment from the USB device.

## Colors

| State | Light | Chat icon |
|---|---|---|
| Working / thinking | Red | 🔴 |
| Terminal tool call | Purple | 🟣 |
| Recognized test command | Blue | 🔵 |
| MCP / external tool call | Orange blink | 🟠 |
| Elevated-permission request | Yellow | 🟡 |
| User-input form | Cyan | 🩵 |
| Tool error | Brief red blink | 🔴 |
| Turn finished or interrupted | Green | 🟢 |
| Turn failed | Red blink | 🔴 |

Across multiple active chats, attention states take priority. Green appears when all detected main chats have stopped; subagent and guardian-review completion does not finish a main chat's light.

## How detection works and its limits

The bridge reads `~/.codex/thread_history_1.sqlite`, `~/.codex/state_5.sqlite`, and active JSONL session files. These are internal Codex formats. No chat text is copied to logs. State is polled every 0.3 seconds; USB colors are refreshed every five seconds to handle reconnection. A failed USB command is retried after ten seconds.

Manual off takes precedence over automatic colors. `blink-status off` writes a persistent `manual-off` flag in `~/Library/Application Support/CodexBlink/`. Heartbeats, chat activity, service restarts, login, and USB reconnection keep the device off while the flag exists. Only explicit `blink-status on` (aliases: `auto`, `resume`) removes the flag. Ordinary agent state commands, including those from Cursor hooks, cannot clear it. `reset` preserves the existing pause setting.

Start and completion detection depend on Codex's history projection. An old resumed chat with a stale projection may not be detected; the bridge does not rebuild Codex history. Tool colors cover the tool call, not the full lifetime of any background process it starts. Test detection uses common command names. Yellow indicates a `require_escalated` request and can also appear when approval is automatic. Cyan is detected for user-input tools, not questions written in ordinary prose.

[Codex cloud orchestration does not support local command hooks](https://learn.chatgpt.com/docs/hooks#hooks-with-cloud-orchestration), so this bridge works independently of hooks and preserves the existing Codex notification configuration.

## Installed files

- `~/Library/Application Support/CodexBlink/codex_blink.py`
- `~/Library/Application Support/CodexBlink/manual-off` (present while manually disabled)
- `~/Library/Application Support/CodexBlink/control.lock` (serializes CLI and service USB writes)
- `~/Library/LaunchAgents/com.amitsheffer.codex-blink.plist`
- `~/Library/Logs/CodexBlink/service.log` (rotated, states and active-chat counts only)
- `~/bin/blink-status`
- Optional: a marked block in `~/.codex/AGENTS.md`

## Inspect

```sh
python3 "$HOME/Library/Application Support/CodexBlink/codex_blink.py" --status
launchctl print "gui/$(id -u)/com.amitsheffer.codex-blink"
tail -20 "$HOME/Library/Logs/CodexBlink/service.log"
```

## Manual off and resume

No need to stop the service to keep the light off:

```sh
"$HOME/bin/blink-status" off
```

Resume automatic agent colors explicitly:

```sh
"$HOME/bin/blink-status" on
```

`on` initially sets red; the running service restores the current agent color on its next poll. The raw `blink1-tool --off` command controls only the device and does not set persistent manual off. Use `blink-status off` for this behavior. `codex_blink.py --state off` also sets persistent manual off. `--status` reports the effective state, `manual_off`, and the underlying `agent_state`.

For manual colors, stop the service, resume if needed, and then set a color:

```sh
launchctl bootout "gui/$(id -u)/com.amitsheffer.codex-blink"
"$HOME/bin/blink-status" on
"$HOME/bin/blink-status" question
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.amitsheffer.codex-blink.plist"
```

## Tests

From the repository root:

```sh
python3 -m unittest discover -s codex -p test_bridge.py -v
```

Tests cover concurrent tools and chats, guardian exclusion, partial JSONL records, asynchronous questions, stale error replay, preservation/idempotency of progress-instruction installation, manual off across heartbeats/restarts, explicit resume, and an in-flight RGB write racing with manual off.

## Uninstall

```sh
launchctl bootout "gui/$(id -u)/com.amitsheffer.codex-blink"
"$HOME/bin/blink-status" off
rm "$HOME/Library/LaunchAgents/com.amitsheffer.codex-blink.plist"
rm -r "$HOME/Library/Application Support/CodexBlink"
```

Remove only the block between `codex-blink-progress:start` and `codex-blink-progress:end` from `~/.codex/AGENTS.md` to disable chat progress instructions. Keep unrelated instructions. The manual CLI, logs, backups, and Homebrew package may be removed separately if no other integration uses them. Cursor hooks and the Codex bridge should not simultaneously control the same device.
