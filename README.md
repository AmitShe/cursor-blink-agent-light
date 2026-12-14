# Cursor & Codex Blink(1) Agent Light

Status light for Cursor and Codex, with a native macOS menu-bar app and optional [Blink(1)](https://blink1.thingm.com/) USB device.

The Cursor integration requires no daemon or background server. The optional Codex Desktop integration uses a local macOS LaunchAgent.

This repository is the full edition used for the author's USB-light setup. The public app without device integration is maintained separately at [agentfly-macos](https://github.com/AmitShe/agentfly-macos). Both share Codex conversation features; this edition also controls and reads the Blink(1).

## macOS app — full app with optional USB light

[Download Agentfly v1.3.4 (Apple Silicon + Intel)](https://github.com/AmitShe/cursor-blink-agent-light/releases/download/v1.3.4/Agentfly-v1.3.4-universal.zip) · [SHA-256 checksum](https://github.com/AmitShe/cursor-blink-agent-light/releases/download/v1.3.4/SHA256SUMS-v1.3.4)

The macOS app is named **Agentfly** and uses a firefly icon, including in native macOS notifications. Version 1.3.4 keeps conversation monitoring active alongside USB readback: named notifications, recent conversations, and usage-limit reset times work with a connected light as well as without one. The panel includes a persistent Hebrew/English picker. The app retains paused-mode sleep, native USB sampling, cached menu images and suppression of unchanged UI updates.

Unzip, quit any running older Agentfly or Codex Blink app, drag **Agentfly.app** to **Applications**, open it, and click the bulb in the menu bar. Requires macOS 13+. Virtual mode reads local Codex activity and works without a bulb, Homebrew, Python, a background service, or developer tools. On/off controls are built in and remember manual off. With a configured USB bridge, the icon follows the device color automatically. Status changes appear as native macOS notifications after permission is granted. The **הודעות סטטוס** switch in the same panel disables only the messages; the icon and light keep working. This preference is saved across restarts. [Notification behavior](codex/README.md#status-notifications).

<p>
  <img src="codex/screenshots/macos-virtual.png" alt="macOS app in virtual mode, showing a blue tests-running indicator, on/off controls and a separate status-notification switch" width="320">
  <img src="codex/screenshots/macos-manual-off.png" alt="macOS app manually switched off, showing a gray bulb and persistent off status" width="320">
  <img width="320" height="232" alt="image" src="https://github.com/user-attachments/assets/bd6a6339-566a-4dcd-baf0-40008b412502" />

</p>

*Virtual mode while tests are running, and persistent manual off. The app interface is in Hebrew; notifications have their own switch.*

Version 1.2 suspends Codex/USB scanning during manual off, wakes on filesystem events, avoids unchanged UI redraws, and uses native USB readback. [Measured resource improvements](codex/README.md#resource-use-and-manual-off-sleep).

The app is ad-hoc signed, not Apple notarized. If macOS blocks first launch, follow [Apple's Open Anyway instructions](https://support.apple.com/en-us/102445) under Privacy & Security. See [full app setup, privacy, building, tests, and USB options](codex/README.md).

## Codex Desktop

Install the Codex bridge and optional colored chat progress updates:

```bash
brew install blink1
python3 codex/install.py --install-progress-instructions
```

See [Codex setup, colors, progress updates, and limitations](codex/README.md). For Cursor, continue with the setup below.

## What this package contains

| Path | Installed to | Purpose |
|---|---|---|
| `bin/blink-status` | `~/bin/blink-status` | CLI that sets light colors |
| `hooks/blink-agent-hook.sh` | `~/.cursor/hooks/blink-agent-hook.sh` | Cursor hook adapter |
| `config/hooks.blink-snippet.json` | merge into `~/.cursor/hooks.json` | Hook event registrations |
| `.cursor/skills/blink-agent-light/SKILL.md` | `~/.cursor/skills/blink-agent-light/` | Agent skill |
| `.cursor/rules/blink-agent-light.mdc` | `~/.cursor/rules/` | Always-on AskQuestion rule |
| `user-rule.txt` | Cursor Settings → User Rules | Global rule (paste manually) |
| `scripts/install.sh` | — | One-shot installer |

## Prerequisites

- macOS (or Linux with `blink1-tool` available)
- [Blink(1)](https://blink1.thingm.com/) USB device
- Cursor with [Agent Hooks](https://cursor.com/docs/agent/hooks) enabled

```bash
brew install blink1
blink1-tool --list
```

## Quick install

```bash
cd /Users/amit.sheffer/privateRepo/cursor-blink-agent-light
chmod +x scripts/install.sh hooks/blink-agent-hook.sh bin/blink-status
./scripts/install.sh
```

Then paste `user-rule.txt` into **Cursor Settings → Rules → User Rules** (required for AskQuestion → cyan in fresh sessions).

Restart Cursor if hooks do not load immediately.

## Color map

| Agent state | Color | How |
|---|---|---|
| Working / thinking | Solid red | Hooks: `beforeSubmitPrompt`, `postToolUse`, `subagentStop`, … |
| Subagent running | Solid purple | Hook: `subagentStart` |
| Shell waiting for approval | Solid yellow | Hook: `preToolUse` (Shell) |
| Shell executing | Solid purple | Hook: `beforeShellExecution` |
| MCP tool running | Orange blink | Hook: `beforeMCPExecution` |
| Turn finished | Solid green | Hooks: `stop`, `afterAgentResponse`, `sessionEnd` |
| Tool failed | Red blink | Hook: `postToolUseFailure` |
| **AskQuestion popup** | **Solid cyan** | **Manual** — agent runs `blink-status question` (no hook) |
| Tests running | Solid blue | Manual — agent runs `blink-status testing` |
| Light off | Off | Manual — `blink-status off` |

## Manual commands

```bash
blink-status working    # red
blink-status waiting    # yellow
blink-status question   # cyan (before AskQuestion)
blink-status testing    # blue
blink-status terminal   # purple
blink-status finished   # green
blink-status error      # red blink
blink-status off        # off
blink-status on         # re-enable automatic colors after manual off
blink-status reset      # fix startup-behavior glitches
```

`blink-status off` persistently disables automatic colors until `blink-status on`
(aliases: `auto`, `resume`). Agent hooks and the Codex service respect this setting,
including after service restart or USB reconnection. Ordinary color commands do
not resume a manually disabled light. This uses shared state under
`~/Library/Application Support/CodexBlink/`; direct `blink1-tool --off` does not
set the persistent override. See [Codex manual control](codex/README.md#manual-off-and-resume).

## Hook events wired

These entries go in `~/.cursor/hooks.json` (see `config/hooks.blink-snippet.json`):

- `beforeSubmitPrompt` → red
- `preToolUse` → yellow (shell approval) or mapped color for `blink-status`
- `postToolUse` → red
- `postToolUseFailure` → red blink
- `subagentStart` → purple
- `subagentStop` → red
- `beforeShellExecution` / `afterShellExecution` → purple / red
- `beforeMCPExecution` / `afterMCPExecution` → orange blink / red
- `stop` / `afterAgentResponse` / `sessionEnd` → green

## AskQuestion (important)

Cursor hooks **do not fire** for the `AskQuestion` popup. The agent must run:

```bash
/Users/amit.sheffer/bin/blink-status question
```

immediately before every `AskQuestion`, then `blink-status working` after the user answers.

The always-on rule + User Rule enforce this for fresh sessions.

## Merge hooks with existing config

If you already have other hooks in `~/.cursor/hooks.json` (e.g. `block-secret-reads.js`), **merge** the blink entries from `config/hooks.blink-snippet.json` — do not replace the whole file.

## Troubleshooting

**Light flashes then turns off**

```bash
blink-status reset
```

**Device not found**

```bash
blink1-tool --list
which blink1-tool
```

**Debug hook events**

```bash
tail -f ~/.cursor/hooks/blink-agent-hook.log
```

**USB blocked in agent Shell tool**

Use `required_permissions: ["all"]` when running `blink-status` from Cursor Agent.

## Uninstall

```bash
rm -f ~/bin/blink-status
rm -f ~/.cursor/hooks/blink-agent-hook.sh
rm -rf ~/.cursor/skills/blink-agent-light
rm -f ~/.cursor/rules/blink-agent-light.mdc
# Remove blink entries from ~/.cursor/hooks.json manually
blink-status off
```

## Files to back up when changing the feature

If you customize this setup, save these paths:

1. `~/bin/blink-status`
2. `~/.cursor/hooks/blink-agent-hook.sh`
3. `~/.cursor/hooks.json` (blink sections)
4. `~/.cursor/skills/blink-agent-light/SKILL.md`
5. `~/.cursor/rules/blink-agent-light.mdc`
6. Cursor **User Rules** text (AskQuestion block)
7. Optional: `no-rules-workspace/.cursor/rules/blink-agent-light.mdc`

This repo folder is a portable copy of items 1–5 plus install docs.
