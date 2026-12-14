# Agentfly (Codex Blink macOS app)

Native menu-bar status light for Codex Desktop, with an optional Blink(1) USB device. The app works without hardware or extra command-line tools. The optional USB bridge uses the same `blink-status` command as the Cursor integration.

## Download the ready-to-run app

[Download Agentfly v1.3.4 for macOS](https://github.com/AmitShe/cursor-blink-agent-light/releases/download/v1.3.4/Agentfly-v1.3.4-universal.zip) · [SHA-256 checksum](https://github.com/AmitShe/cursor-blink-agent-light/releases/download/v1.3.4/SHA256SUMS-v1.3.4).

Agentfly uses a firefly icon. With or without a connected USB light, macOS notifications identify each active Codex conversation or visible subagent by its name, and notifications are grouped by conversation in Notification Center. The menu-bar panel also lists recent conversations and has a persistent **שפה / Language** setting for Hebrew or English. The selected language updates the panel, menu-bar tooltip, state labels and notifications. Hebrew remains the default.

A Codex `usageLimitExceeded` failure appears as **מגבלת שימוש / Usage limit reached** instead of a generic error. When Codex supplies a "try again at" time, the menu-bar status, conversation list, and notification show that local time and the limit indicator remains visible until then. A new active turn takes precedence. Generic errors, and limit errors without a parseable reset time, return to neutral after 30 seconds when no chat is active.

1. Quit any running older Agentfly or Codex Blink app, unzip the download, and drag **Agentfly.app** to **Applications**.
2. Open it and click the bulb in the menu bar.
3. Use **הדלקה** / **כיבוי** to enable or pause the indicator.
4. Use **הודעות סטטוס** to turn macOS status notifications on or off independently.

Requires macOS 13 or later. The same download supports Apple Silicon and Intel. No USB light, Python, Homebrew, developer tools, service, or Terminal setup is needed for virtual mode. With no configured USB bridge, the app automatically reads the current Mac user's local Codex history and shows the agent state in the menu bar. If Codex has not run locally yet, it displays **ממתין ל־Codex**. Virtual on/off is persistent across app restarts. It does not enable or disable Codex itself.

The download is ad-hoc signed for integrity, but is not Developer ID signed or Apple notarized. On first open, macOS may block it. After attempting to open it, use **System Settings → Privacy & Security → Open Anyway** if you trust this build. See [Apple's instructions](https://support.apple.com/en-us/102445). The release includes `SHA256SUMS-v1.3.4` for verification. The app makes no network requests and does not copy chat text to logs.

For automatic startup, add Agentfly to your Mac's login items. The source installer below can also create a login agent.

## Editions

This is the full edition for the author's USB setup. The [public standalone edition](https://github.com/AmitShe/agentfly-macos) has no USB/device integration. The full edition includes the same conversation, notification and language features and adds the light bridge, native USB readback and persistent device controls. Normal launch detects a configured light automatically; reserve `--virtual` for explicitly forcing hardware-free operation. Do not install both editions into the same `Agentfly.app` path.

## Optional USB bridge installation

From the repository root:

```sh
brew install blink1
blink1-tool --list
python3 codex/install.py --install-progress-instructions
```

The first connected Blink(1) is used by default. Select one explicitly with `--serial SERIAL`. Intel Homebrew users can pass `--tool /usr/local/bin/blink1-tool`.

The installer can also run from this standalone package as `python3 install.py`. It backs up replaced files and retries briefly while launchd shuts down the previous process.

## Menu-bar control for macOS

Build the app from source (Xcode command-line tools required):

```sh
python3 codex/install-menubar.py
```

This builds `~/Applications/Agentfly.app` and starts a per-user login agent. The bridge is optional. In the standalone package, run `python3 install-menubar.py`. Add `--universal` to build for both CPU architectures, or use `--build-only --app PATH` to produce a bundle without installing a login agent.

Click the bulb in the menu bar to open Hebrew **הדלקה** / **כיבוי** controls. While enabled, the icon, panel bulb, and color label follow the RGB reported by the USB device, sampled every 0.25 seconds, including automatic blinking and changes made from Terminal. Mk2/Mk3 readback uses native IOKit feature reports without launching a process per sample; the CLI remains a fallback for unsupported devices or failed native access. The reader selects the tool and device serial from the bridge's LaunchAgent configuration. It skips USB samples while a writer holds the shared lock; conversation monitoring continues without waiting for the writer. Manual off appears gray; a missing USB device falls back to the virtual monitor. LED gamma correction is converted for screen display so mixed colors remain recognizable. Sampling adds a small delay and does not reproduce every frame of a fade.

If hardware, `blink1-tool`, or the bridge CLI is absent, the app switches to **מצב וירטואלי · ללא נורה**, using its native read-only SQLite/JSONL monitor instead of USB. Reconnecting a configured USB device restores hardware readback automatically. The UI labels the current mode. `--virtual` forces virtual mode when launching the app executable for testing. The virtual monitor shares the bridge's state mapping and history-projection limitations described below.

Off uses the same persistent override as `blink-status off`; On resumes automatic colors. The app reports command errors without blocking the interface.

The app launches at login. **סגירה** closes the control app and preserves the light's current mode; open Agentfly from Applications to show it again. Closing the popover by clicking outside leaves the menu-bar control running.

## Status notifications

Agentfly uses native macOS notifications instead of app-drawn toasts. When local conversation history is available, the notification title includes a colored state marker and the conversation or subagent name; its body is the new state. macOS shows the fixed Agentfly app icon, with no extra image attachment. USB readback runs alongside conversation monitoring. The menu-bar bulb follows physical RGB while the panel lists conversations and reset times. Without any available conversations, USB mode falls back to observed-color notifications. Related notifications use the same thread identifier so macOS groups them by conversation. The app requests notification permission when it first needs to send one. macOS controls placement, presentation time, and Notification Center history according to the user's settings. Version 1.3.3 uses a new app identifier to replace the old Codex Blink notification icon; macOS may ask for notification permission again. The app copies the previous language and notification-switch preferences on first launch.

The **הודעות סטטוס** switch in the menu-bar panel controls only these messages. Turning it off cancels pending deliveries and suppresses future notifications; it does not erase messages already delivered to Notification Center. The icon and light continue updating. The preference persists across app restarts and defaults to on. Re-enabling it does not replay old statuses. macOS notification permission can also be changed in System Settings.

The initial status on app launch is silent. Rapid changes are combined after a half-second settling delay. Dark frames during blinking do not create repeated off/on messages; sustained physical black is treated as off after one second. No periodic timer is added for notifications.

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

The bridge reads `~/.codex/thread_history_1.sqlite`, `~/.codex/state_5.sqlite`, and active JSONL session files. These are internal Codex formats. No chat text is copied to logs. While enabled, state is polled every 0.3 seconds; USB colors are refreshed every five seconds to handle reconnection. Unchanged database catalogs are reused until SQLite data versions change, and unchanged rollout files are not reopened. A failed USB command is retried after ten seconds.

Manual off takes precedence over automatic colors. `blink-status off` writes a persistent `manual-off` flag in `~/Library/Application Support/CodexBlink/`. Heartbeats, chat activity, service restarts, login, and USB reconnection keep the device off while the flag exists. Only explicit `blink-status on` (aliases: `auto`, `resume`) removes the flag. Ordinary agent state commands, including those from Cursor hooks, cannot clear it. `reset` preserves the existing pause setting.

Start and completion detection depend on Codex's history projection. An old resumed chat with a stale projection may not be detected; the bridge does not rebuild Codex history. Tool colors cover the tool call, not the full lifetime of any background process it starts. Test detection uses common command names. Yellow indicates a `require_escalated` request and can also appear when approval is automatic. Cyan is detected for user-input tools, not questions written in ordinary prose.

[Codex cloud orchestration does not support local command hooks](https://learn.chatgpt.com/docs/hooks#hooks-with-cloud-orchestration), so this bridge works independently of hooks and preserves the existing Codex notification configuration.

## Resource use and manual-off sleep

Version 1.2 stops Codex/USB scanning during manual off. The menu-bar app removes its refresh timer and waits for directory-change notifications. The Python bridge closes its history connection, stops heartbeat writes, and waits through kqueue (with a one-second signal/shutdown check). Removing the manual-off flag wakes updates without needing to relaunch either process. The processes remain resident; manual off is a sleeping mode rather than process termination.

While enabled, the app publishes UI state and rebuilds its menu-bar image only when the visible state changes. It reads supported devices through IOKit instead of spawning `blink1-tool` four times per second. The popover is constructed on open and released on close.

Measured on the same Mac mini over 10 seconds per mode, with the popover closed:

| Process / mode | Before CPU | After CPU | Background child launches before → after |
|---|---:|---:|---:|
| Menu-bar app, manually off | 11.17% | 0.10% | 38 → 0 |
| Menu-bar app, enabled | 10.87% | 1.10% | 39 → 0 |
| Python bridge, manually off | 0.90% | 0.00% | 2 → 0 |
| Python bridge, enabled | 0.70% | 0.60% | 2 → 2 |

CPU is measured per logical core for each parent process; short-lived child-process CPU is excluded. These are short local measurements, not guarantees for every Mac or workload. Enabled-mode bridge heartbeats intentionally remain. Memory measurements are included in the raw report but are not treated as a before/after improvement because the old process had been resident much longer. See [measurement data](performance/mac-mini-v1.2.json).

## Installed files

- `~/Library/Application Support/CodexBlink/codex_blink.py`
- `~/Library/Application Support/CodexBlink/manual-off` (present while manually disabled)
- `~/Library/Application Support/CodexBlink/control.lock` (serializes CLI and service USB writes)
- `~/Library/LaunchAgents/com.amitsheffer.codex-blink.plist`
- `~/Library/Logs/CodexBlink/service.log` (rotated, states and active-chat counts only)
- `~/bin/blink-status`
- Optional: a marked block in `~/.codex/AGENTS.md`
- Optional menu-bar app: `~/Applications/Agentfly.app`
- Optional UI login agent: `~/Library/LaunchAgents/com.amitsheffer.codex-blink-menubar.plist`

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

Run the native menu-bar integration tests from the repository root:

```sh
bash codex/test-menubar.sh
```

These tests use fake USB commands and temporary Codex databases. Combined-mode coverage verifies named notifications and usage-limit reset times with USB connected, continued conversation monitoring during a busy USB write, pause/resume, and zero unchanged UI publications. Notification tests cover persistent independent preferences, initial silence, change coalescing, pending-delivery cancellation, and suppression of dark blink frames. They also assert zero USB work and no periodic refresh timer during manual off, filesystem-triggered wake/resume, unchanged-value publication suppression, and paused bridge scan/heartbeat suppression. They cover hardware colors, disconnect fallback, configured-device selection, clean-machine virtual operation, native on/off, concurrent chats, questions, partial JSONL records, and persistent virtual off across restarts.

## Uninstall

```sh
launchctl bootout "gui/$(id -u)/com.amitsheffer.codex-blink"
"$HOME/bin/blink-status" off
rm "$HOME/Library/LaunchAgents/com.amitsheffer.codex-blink.plist"
rm -r "$HOME/Library/Application Support/CodexBlink"
```

Remove only the block between `codex-blink-progress:start` and `codex-blink-progress:end` from `~/.codex/AGENTS.md` to disable chat progress instructions. Keep unrelated instructions. The manual CLI, logs, backups, and Homebrew package may be removed separately if no other integration uses them. Cursor hooks and the Codex bridge should not simultaneously control the same device.

To remove the menu-bar app, close it, unload `gui/$(id -u)/com.amitsheffer.codex-blink-menubar` with `launchctl bootout`, and remove its app bundle and login-agent plist listed above. This does not remove the background bridge.
