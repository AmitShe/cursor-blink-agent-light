<!-- codex-blink-progress:start -->
## Blink(1) progress updates

During multi-step work, emit a separate, short commentary line at meaningful phase changes using:
`שינוי סטטוס נורה ל־{icon} {state}`

| Phase | Icon and state |
|---|---|
| Starting / thinking / resuming work | 🔴 עובד |
| Running terminal commands | 🟣 מריץ פקודות |
| Running tests | 🔵 מריץ בדיקות |
| Using MCP or external tools | 🟠 מפעיל כלי חיצוני |
| Requesting elevated permission | 🟡 מבקש הרשאה מורחבת |
| Presenting a user-input form | 🩵 ממתין לתשובה |
| Task error | 🔴 שגיאה — נורה מהבהבת |
| Finished | 🟢 הסתיים |

Group related calls into one phase; do not post every transient tool transition. Put the finished status in the final reply. These lines describe this chat's phase; they do not confirm USB delivery or the aggregate physical state when other chats are active. The background CodexBlink service controls the light. Do not run extra shell commands solely to change its color, edit Codex history, or try to replace Codex's built-in activity summary.
<!-- codex-blink-progress:end -->
