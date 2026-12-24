<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/Brand/Narr8-N-White.svg">
    <img src="Resources/Brand/Narr8-N-Black.svg" width="112" alt="Narr8 waveform logo">
  </picture>
</p>

<h1 align="center">Narr8</h1>

<p align="center">
  Listen to an article, a paragraph, or a sentence on your Mac.<br>
  Press a shortcut and follow along as each word lights up.
</p>

<p align="center">
  <a href="#download">Download</a> ·
  <a href="#first-listen">First listen</a> ·
  <a href="#features">Features</a> ·
  <a href="#voices">Voices</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="https://github.com/diegobr4ndo/Narr8/issues">Support</a>
</p>

<p align="center">
  <a href="https://github.com/diegobr4ndo/Narr8/releases/latest"><img src="https://img.shields.io/github/v/release/diegobr4ndo/Narr8?label=release&amp;color=155d5c" alt="Latest release"></a>
  <a href="#download"><img src="https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20Silicon-222222" alt="macOS 14 or later on Apple Silicon"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--or--later-155d5c" alt="GPL 3.0 or later"></a>
</p>

<p align="center">
  <img src="docs/assets/readme/player.png" width="402" alt="Floating player with Automatic mode, highlighting, pause, speed, and a seek bar with total duration">
</p>

## Download

**[Download Narr8 for Mac ↓](https://github.com/diegobr4ndo/Narr8/releases/latest/download/Narr8.dmg)** &nbsp; · &nbsp; [ZIP](https://github.com/diegobr4ndo/Narr8/releases/latest/download/Narr8.zip) &nbsp; · &nbsp; [All releases](https://github.com/diegobr4ndo/Narr8/releases)

You'll need a Mac with **Apple Silicon** and **macOS 14 Sonoma or later**. Narr8 is free and open source. The built-in Mac voices work without an account.

1. Open **Narr8.dmg** and drag **Narr8** into **Applications**.
2. Eject the disk image and open **Narr8** from Applications.
3. Choose **Reader** in the sidebar to try it out.

> [!IMPORTANT]
> This build is ad hoc signed and has not been notarized by Apple. If macOS says it can't verify the developer, review [Apple's instructions](https://support.apple.com/en-us/102445). If you trust this download, open **System Settings → Privacy & Security** and choose **Open Anyway** for Narr8. You can also [build from source](#build-from-source).

## First listen

Paste a paragraph into **Reader** and click **Read aloud**. You can try this before granting any screen permissions.

<p align="center">
  <img src="docs/assets/readme/reader.png" width="760" alt="Reader highlighting the word dolphins in a sample passage about a ferry crossing">
</p>

To listen from another app, press <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>N</kbd> and hover over the player. Open the dropdown beside **Auto** or **Selected**.

| Choose | What Narr8 reads | Permission |
| --- | --- | --- |
| **Automatic** | The main passage visible in the active window, skipping menus and sidebars where possible | Screen Recording |
| **Selected Text** | Only the words you select in the other app | Accessibility |

Return to the window you want to hear and press <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>R</kbd>. Narr8 remembers the mode you chose. If you choose **Selected Text** and nothing is selected, it stops there.

## Features

### A player that stays out of the way

<p align="center">
  <img src="docs/assets/readme/player-compact.png" width="76" alt="Collapsed player">&nbsp;&nbsp;
  <img src="docs/assets/readme/player-selected.png" width="402" alt="Expanded player in Selected Text mode">
</p>

- **Move it.** Drag the waveform wherever you want. Hover to expand the controls.
- **Follow the words.** The mint highlighter turns on word tracking. A floating caption appears when an app can't share a word's position.
- **Set the pace.** Click the speed to adjust it from 0.5× to 2×. The time on the right shows the full reading at that speed.
- **Go back a sentence.** Drag the playback bar to seek. Pause, resume, and replay use the same recording.
- **Change the shortcuts.** Open **Settings → General** to customize both shortcuts or turn off automatic collapse.

<p align="center">
  <img src="docs/assets/readme/player-rendering.png" width="402" alt="An audio recording rendering the second of three sections"><br>
  <sub>The moving bar shows preparation progress. Playback starts once the whole reading is ready.</sub>
</p>

### Voices

Start with a voice installed on your Mac. To hear a different one, choose **Voices**, select a provider, and click **Preview**.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/voices-dark.png">
    <img src="docs/assets/readme/voices.png" width="760" alt="Voice picker with a searchable sample catalog and a preview button">
  </picture>
</p>

| Provider | What you need |
| --- | --- |
| macOS | An installed Mac voice |
| ChatGPT Sound | Your own eligible ChatGPT account, Codex, and access to Sound |
| OpenAI, ElevenLabs, or Google Gemini | Your own API key for that service |
| OpenAI-compatible server | A speech endpoint, model ID, voice ID, and a key if required |

**Focus** chooses which lines to read in Automatic mode. **Voices** chooses who reads them. You can keep Focus on your Mac while using a cloud voice.

[Set up a voice or Focus provider →](docs/VOICES.md)

### Listening history

See listening time, words read, pace, and streaks for the last week, month, or all time. Choose Light, Dark, or System appearance in Settings.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/insights-dark.png">
    <img src="docs/assets/readme/insights.png" width="760" alt="Insights dashboard with listening time, words per minute, provider totals, and a daily activity calendar">
  </picture><br>
  <sub>Screenshots use sample text, voices, and listening history. <a href="docs/assets/readme/insights.png">Light</a> · <a href="docs/assets/readme/insights-dark.png">Dark</a></sub>
</p>

## Privacy

For on-device reading, choose **macOS** in Voices and **On Mac** in Connections → Focus. Narr8 recognizes text locally from a single image of the active window. The image stays on your Mac.

**Cloud services receive text when you start a reading.** A cloud Focus provider receives recognized lines from the window. A cloud voice receives the passage to speak. There is no extra confirmation before sending. Use **Selected Text** to limit the passage or **Reader** to paste it yourself.

<p align="center">
  <img src="docs/assets/readme/permissions.png" width="720" alt="Settings showing separate green checks for Accessibility and Screen Recording">
</p>

Green checks show the permissions macOS has granted. You can review them under **Settings → Permissions &amp; privacy**.

[What gets saved and how to clear it](docs/PRIVACY.md) · [Troubleshooting](docs/TROUBLESHOOTING.md)

## Build from source

With Xcode installed, run these commands in Terminal.

```sh
git clone https://github.com/diegobr4ndo/Narr8.git
cd Narr8
./scripts/build-app.sh
open dist/Narr8.app
```

[Project layout](CONTRIBUTING.md#find-your-way-around) · [Build and test](CONTRIBUTING.md#build-and-test) · [Signing](CONTRIBUTING.md#signing) · [Brand assets](Resources/Brand)

## License

Narr8 is available under the [GNU General Public License, version 3 or later](LICENSE).
