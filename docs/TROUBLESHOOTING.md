# Troubleshooting

## The app won't open

The download is for Apple Silicon and macOS 14 or later. Move Narr8 to Applications before launching it. If macOS can't verify the developer, check the release and review [Apple's guidance](https://support.apple.com/en-us/102445). If macOS says the file is damaged or malicious, stop and investigate.

To check a download, get **SHA256SUMS.txt** from the same [release](https://github.com/diegobr4ndo/Narr8/releases). In Terminal, open the folder containing both files and run the command for your download.

```sh
shasum -a 256 Narr8.dmg
```

For the ZIP, use `shasum -a 256 Narr8.zip`. The result should match the line for that file.

## The permission is enabled but Narr8 shows no check

Quit other copies with **⌘Q**. Open the one in Applications and return to **Settings → Permissions & privacy**. If an older copy owns the permission, click **Show in Finder** and replace the old entry in the affected macOS privacy pane with this copy. Reopen Narr8 if macOS asks.

## Narr8 reads the wrong passage

Automatic mode looks for an article in the active window. Zoom in on small text. After scrolling or moving a window, start a new reading to refresh word positions. For an exact excerpt, change the player dropdown to **Selected Text**, highlight the passage in its original app, then press **⌥⌘R**. If the app doesn't share selections, paste the passage into **Reader**.

## The voice sounds wrong

Check the text in **Reader** first. If a word is wrong there, try Selected Text. If the text is correct, preview the chosen voice and listen at 1×. ChatGPT Sound can add, miss, or mispronounce words. See [voice checks and limits](VOICES.md#chatgpt-speech-without-an-api-key). The Mac voice is available offline.

## The shortcut does nothing

Open **Settings → General**. Check for a shortcut conflict and choose another combination if needed. Closing the window leaves Narr8 in the menu bar. Quitting the app disables both shortcuts.

## Remove Narr8

If you want to remove saved keys or statistics, remove them in Connections and Settings first. Revoke permissions in macOS System Settings, quit with **⌘Q**, and move Narr8 from Applications to the Trash. Deleting the app can leave preferences and Keychain entries on your Mac. The separate Codex account and any provider history remain under your control.

## Report an issue

[Open an issue](https://github.com/diegobr4ndo/Narr8/issues/new) with your macOS version, Narr8 version, reading mode, and steps to reproduce. Use a made-up sample sentence. Leave out API keys, account details, personal documents, and private screenshots.

[Back to Narr8](../README.md)
