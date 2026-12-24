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

| Area | Start here |
| --- | --- |
| App and player | [Application](Sources/Narr8/Application.swift), [ReaderModel](Sources/Narr8/ReaderModel.swift), [PlayerPanel](Sources/Narr8/PlayerPanel.swift) |
| Screen text | [ScreenReader](Sources/Narr8/ScreenReader.swift), [ArticleDetector](Sources/Narr8/ArticleDetector.swift), [FocusService](Sources/Narr8/FocusService.swift) |
| Voices and audio | [SpeechService](Sources/Narr8/SpeechService.swift), [NarrationRenderer](Sources/Narr8/NarrationRenderer.swift), [PlaybackEngine](Sources/Narr8/PlaybackEngine.swift) |
| Tests | [Offline fixtures](Tests/Narr8Tests) |

Before opening a pull request, run the tests and explain how to reproduce the change. For UI changes, include a screenshot with fictional text and listening history. Keep accounts, credentials, recordings, and private documents out of commits, logs, and issues.

## Signing

The default local build reuses a private signing identity in your Mac's developer directory so macOS can recognize successive builds. Keep it outside Git. The script never adds it to the system trust store.

Use `CODE_SIGN_IDENTITY=- ./scripts/build-app.sh` for an ad hoc build. These builds can require fresh permissions after updates. To distribute a notarized build, use a Developer ID Application identity and follow [Apple's notarization instructions](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) before packaging it.

Contributions use the project's [GPL-3.0-or-later license](LICENSE).
