# Privacy and permissions

Narr8 works with an installed Mac voice and on-device text recognition. You can use Reader without granting either screen permission.

| Action | What Narr8 accesses | What leaves your Mac |
| --- | --- | --- |
| Paste into Reader | The text you enter | The passage if you choose external speech |
| Read Selected Text | The focused app's selection and word positions through Accessibility | The passage if you choose external speech |
| Read in Automatic mode | One image of the active window, analyzed locally with Vision | Recognized lines if you choose cloud Focus, plus the chosen passage if you use external speech |
| Preview a cloud voice | A short sample sentence | The sample sentence and voice settings |
| Open Insights | Local daily totals | Nothing |

## Keep a reading local

Choose **macOS** under **Voices** and **On Mac** under **Connections → Focus**. For sensitive text, paste just the part you need into Reader. Automatic mode can include surrounding text if the layout is unusual.

If you opt into a cloud provider, pressing read starts submission without an extra prompt. A submitted job can finish even after you cancel. Check your provider's retention settings, usage limits, and billing. ChatGPT Sound may keep prompts and audio in your private history.

## What stays on your Mac

- **Credentials.** Narr8 stores API keys and ChatGPT Focus credentials in Keychain. Codex manages its own ChatGPT sign-in for Sound. Every installation uses the accounts configured on that Mac.
- **Preferences.** The voice, model, server address, theme, shortcuts, and reading settings are local. Keep secrets out of custom server URLs.
- **Text and audio.** Narr8 keeps the active passage in memory. It uses a private temporary directory for audio so you can seek and replay. Stop and clear, replace the reading, or quit normally to discard the recording. Clear the Reader draft separately or quit.
- **Listening history.** Insights stores daily word counts, listening time, session counts, and provider totals. Open **Settings → Permissions & privacy → Reset statistics** to erase them. Narr8 has no analytics server.

## Review access

Open **Settings → Permissions & privacy**. A green check means macOS reports access for this running copy. Use **Open Settings** to review or revoke access. Automatic mode uses a single window snapshot. If Accessibility is already available, Narr8 can compare the spelling of visible words with a matching line in a focused text area.

[Voice setup](VOICES.md) · [Troubleshooting](TROUBLESHOOTING.md) · [Back to Narr8](../README.md)
