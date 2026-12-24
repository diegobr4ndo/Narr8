# Contributing to Narr8

## Build and test

Use a Mac with Xcode and Swift 5.10 or newer. Swift 6.2 and the macOS 26 SDK or newer enable optional on-device English speech checks. There are no third-party Swift package dependencies.

```sh
swift test
./scripts/build-app.sh
open dist/Narr8.app
```

You can also open `Package.swift` in Xcode. The build script accepts `debug` or `release` and creates an app and ZIP for the current Mac's architecture. Use the built app when testing global shortcuts or macOS permissions.

## Find your way around

Open [Sources/Narr8](Sources/Narr8) and choose the part of the app you want to change.

| Folder | What lives here |
| --- | --- |
| [App](Sources/Narr8/App) | App startup, window management and the [reader model](Sources/Narr8/App/ReaderModel.swift) that coordinates a reading |
| [Core](Sources/Narr8/Core) | Preferences, reading plans and listening history |
| [UI](Sources/Narr8/UI) | Shared [colors and styles](Sources/Narr8/UI/Design.swift) and the Narr8 logo view |
| [UI/Dashboard](Sources/Narr8/UI/Dashboard) | [Reader and Settings](Sources/Narr8/UI/Dashboard/ReadingViews.swift) and [Insights](Sources/Narr8/UI/Dashboard/InsightsView.swift) |
| [UI/Player](Sources/Narr8/UI/Player) | [Floating player](Sources/Narr8/UI/Player/PlayerPanel.swift), waveform, controls and [word highlighting](Sources/Narr8/UI/Player/Highlight.swift) |
| [UI/Voices](Sources/Narr8/UI/Voices) | Voice picker, previews and provider connections |
| [Services/Capture](Sources/Narr8/Services/Capture) | Screen text recognition, selection positions and article detection |
| [Services/Audio](Sources/Narr8/Services/Audio) | Speech generation, pronunciation, word timing and playback |
| [Services/ChatGPT](Sources/Narr8/Services/ChatGPT) | ChatGPT sign-in, Codex communication and Sound requests |
| [Support](Sources/Narr8/Support) | Global keyboard shortcuts and macOS permission checks |

[Tests/Narr8Tests](Tests/Narr8Tests) follows the same groups. For example, [NarrationRenderer.swift](Sources/Narr8/Services/Audio/NarrationRenderer.swift) has its tests in [Services/Audio/NarrationRendererTests.swift](Tests/Narr8Tests/Services/Audio/NarrationRendererTests.swift).

### Artwork and packaging

- [Resources/Brand](Resources/Brand) has the SVG logos for the README and web. [Sources/Narr8/Logos](Sources/Narr8/Logos) holds the PDFs that Swift embeds in the app.
- [docs/assets/readme](docs/assets/readme) holds the screenshots used by the [README](README.md) and [voice guide](docs/VOICES.md).
- [scripts](scripts) contains the build, icon and signing tools. The app's bundle settings live in [Resources/Info.plist](Resources/Info.plist).

## Before opening a pull request

Run the tests and explain how to reproduce the change. For UI changes, include a screenshot with fictional text and listening history. Keep accounts, credentials, recordings, and private documents out of commits, logs, and issues.

## Signing

The default local build reuses a private signing identity in your Mac's developer directory so macOS can recognize successive builds. Keep it outside Git. The script never adds it to the system trust store.

Use `CODE_SIGN_IDENTITY=- ./scripts/build-app.sh` for an ad hoc build. These builds can require fresh permissions after updates. To distribute a notarized build, use a Developer ID Application identity and follow [Apple's notarization instructions](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) before packaging it.

Contributions use the project's [GPL-3.0-or-later license](LICENSE).
