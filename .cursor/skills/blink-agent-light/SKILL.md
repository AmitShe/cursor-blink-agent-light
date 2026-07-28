---
name: blink-agent-light
description: Control a Blink(1) USB RGB light directly from Cursor using blink1-tool. Use this when starting, running, waiting, testing, completing, failing, or manually turning off Cursor agent work. Before AskQuestion, run blink-status question because AskQuestion does not trigger Cursor hooks.
---

# Blink Agent Light

Use the local `blink-status` CLI wrapper to update the Blink(1) USB status light while working in Cursor.

This skill uses only `blink1-tool`; it does not require a Node service, daemon, or background server.

Cursor hooks handle most states automatically via `~/.cursor/hooks/blink-agent-hook.sh`. Use manual `blink-status` only where hooks cannot see the event (especially **AskQuestion**).

## Always-on rule (required for fresh sessions)

An `alwaysApply` rule is installed at:

- `~/.cursor/rules/blink-agent-light.mdc`
- `no-rules-workspace/.cursor/rules/blink-agent-light.mdc`

For global coverage in every workspace, also paste the same AskQuestion block into **Cursor Settings → Rules → User Rules** (see `~/.cursor/blink-agent-light-user-rule.txt`).

## Required setup

The user must have `blink1-tool` installed and the `blink-status` script available on `PATH`.

Check:

```bash
blink1-tool --list
blink-status --help
```

If `blink1-tool` is missing on macOS:

```bash
brew install blink1
```

Prefer the absolute path when running from a Shell tool call:

```bash
/Users/amit.sheffer/bin/blink-status question
```

## State mapping

| Agent state | Command | Light |
|---|---|---|
| Starting / running / thinking | `blink-status working` | solid red |
| Subagent running (`subagentStart` hook) | `blink-status terminal` | solid purple |
| Subagent finished (`subagentStop` hook) | `blink-status working` | solid red |
| Waiting for shell approval | `blink-status waiting` | solid yellow |
| **AskQuestion popup open** | **`blink-status question`** | **solid cyan** |
| Needs user input / blocked | `blink-status attention` | orange blink |
| Running tests / verification | `blink-status testing` | solid blue |
| Running terminal command | `blink-status terminal` | solid purple |
| Agent turn finished (hooks) | `blink-status finished` | solid green |
| Tool failed (`postToolUseFailure` hook) | `blink-status error` | red blink |
| Manual off | `blink-status off` | off |

## AskQuestion (required)

Cursor hooks do **not** fire for the AskQuestion popup. Before **every** `AskQuestion` tool call, run this Shell command immediately first (use `required_permissions: ["all"]` if USB access is blocked):

```bash
/Users/amit.sheffer/bin/blink-status question
```

Rules:

- Run it in the Shell tool in the turn **immediately before** `AskQuestion`.
- Do not skip it because hooks "should" handle waiting states.
- Use `question` (cyan), not `waiting` (yellow) or `finished` (green).
- **Immediately after `AskQuestion` returns** (user answered), run `blink-status working` before any other tool call so the light goes back to red.
- If the Blink command fails, continue with `AskQuestion` anyway.

## Operating rules

- Hooks already set red, purple, green, and yellow for most agent lifecycle events; do not duplicate those unless this skill says to.
- Before running tests, run `blink-status testing`.
- Do not call `blink-status finished` manually after each turn; the `stop` hook already sets green.
- When the task fails or cannot proceed because of an error, run `blink-status error`.
- Finished stays green until the next event or an explicit `blink-status off` command.
- Use `blink-status off` only when the user explicitly asks to turn the light off.
- If a Blink command fails, continue the main task and briefly mention the Blink issue only if relevant.

## Useful commands

```bash
blink-status working
blink-status waiting
blink-status question
blink-status attention
blink-status testing
blink-status terminal
blink-status finished
blink-status error
blink-status off
blink-status reset
```

## Reset note

If the light flashes briefly and turns off after a color command, reset stored startup behavior:

```bash
blink-status reset
```

This runs `blink1-tool --setstartup 0,0,0,0`, stops any pattern, and turns the light off.
