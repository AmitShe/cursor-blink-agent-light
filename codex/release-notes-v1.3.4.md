Agentfly 1.3.4 keeps all conversation features active with the USB light connected.

- Physical RGB still drives the bulb icon; named conversations, visible subagents and usage-limit reset times remain available in the panel and macOS notifications.
- A busy USB writer skips only the device sample; local conversation changes continue to update.
- Retains native USB reads, paused-mode sleep, cached menu images, incremental history monitoring and unchanged-value publication suppression.
- Keeps Hebrew/English settings, notification preferences and manual-off state.
- Clarifies the full USB edition and the separate public standalone repository.

Validation: native control, monitor, notification and efficiency tests, including combined hardware/conversation regressions; 16 Python bridge tests. Universal build for Apple Silicon and Intel; macOS 13+.

The app is ad-hoc signed, not Apple notarized. If macOS blocks it, use Privacy & Security → Open Anyway yourself after verifying the ZIP checksum. This release does not change macOS notification authorization.
