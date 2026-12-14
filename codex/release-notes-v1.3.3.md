Agentfly 1.3.3 fixes the macOS notification appearance and usage-limit reset time.

- New notifications show the Agentfly app icon and the existing colored status marker, conversation or subagent name, and status text. The extra image attachment is gone.
- Agentfly now has its own app identifier, separate from the old Codex Blink installation. Clicking its notifications does not change the lamp state. Previous language and notification-switch preferences are copied on first launch. macOS may ask for notification permission again.
- Usage-limit messages with a full reset date, such as `Dec 14th, 2026 3:39 AM`, now show the local reset time and remain visible until then.

Requires macOS 13 or later. The ZIP contains an ad-hoc signed universal app for Apple Silicon and Intel. Quit an older Agentfly or Codex Blink app, unzip the ZIP, replace **Agentfly.app** in Applications, and open it. If macOS blocks the first launch, use **System Settings → Privacy & Security → Open Anyway** if you trust the download. Verify the ZIP with `SHA256SUMS-v1.3.3`.
