# Voices and accounts

The default macOS voice works on device. Choose **Voices** to change the speech provider. Previews and readings use the selected service.

## ChatGPT speech without an API key

1. Install or update the ChatGPT Mac app with Codex or the official signed Codex CLI. Enable [Sound in ChatGPT and Codex](https://help.openai.com/en/articles/20001764-generating-sound-in-chatgpt-and-codex) on your paid plan.
2. In Narr8, click **Voices → Use ChatGPT**. Narr8 checks the current Codex sign-in and loads the public Sound voice catalog. If prompted, click **Sign in with ChatGPT** and finish in your browser. Codex manages this login. If Codex is configured for a different login method, switch to ChatGPT in Codex first.
3. Choose a voice and click **Preview**. Try a paragraph in **Reader**, or choose a reading mode in the overlay and press **⌥⌘R** in another app.

Narr8 uses the local [Codex app server](https://developers.openai.com/codex/app-server) to call the Sound plugin directly in an ephemeral, read-only thread. The integration depends on the installed Codex version and Sound availability. There is no model turn or shell command for the passage. Codex handles the ChatGPT sign-in. Narr8 does not read your login files, ask for your ChatGPT password, or switch to API billing. The optional Focus login below is separate.

The ChatGPT option uses Sound's VoiceCaster catalog. Each request contains the selected voice ID, a fixed sampling seed and a timed transcript. Narr8 joins wrapped words, leaves time for short words and expands common English titles, times, prices and initialisms in the spoken copy. Square brackets become parentheses so enclosed words stay in the reading. The original text remains in place for highlighting.

For long readings, Narr8 returns to the same original voice reference roughly every 20 seconds, preferring complete sentences. It checks for large, sustained pitch changes and evens out volume jumps. With an installed English [SpeechTranscriber](https://developer.apple.com/videos/play/wwdc2025/277/) model on macOS 26 or later, Narr8 also compares English audio against the source on your Mac. It uses the resulting word times for highlighting. No microphone, separate cloud transcription service or automatic model download is involved.

**Voices → Correct misread sections** is on by default. A completed recording with significant extra speech, missing words or a large pitch shift gets one new take with the same voice. If the check fails again, Narr8 stops before playback. Turn off corrections to stop at the first detected problem. Service errors never trigger a correction. Without a compatible installed model, the speech comparison is skipped. These checks can miss individual mispronunciations or changes in tone, and the local transcription can be wrong.

Every preview, section and correction counts toward your ChatGPT plan. Longer passages may take time to prepare. Seeking and replaying a completed recording use no new requests. Cancelling stops local work, but a submitted job can still complete. Sound may keep prompts and recordings in your private ChatGPT history.

## Other providers

Use **Connections → Voice APIs** to save a speech key. External speech services receive the text they speak and may charge for it.

| Voice provider | Configuration |
| --- | --- |
| macOS | Installed system voices, no account needed |
| [OpenAI Realtime](https://developers.openai.com/api/docs/guides/realtime-conversations/) | OpenAI API key with Realtime access |
| [ElevenLabs](https://elevenlabs.io/docs/api-reference/text-to-speech/convert) | API key, with optional access to list personal voices |
| [Google Gemini](https://ai.google.dev/gemini-api/docs/speech-generation) | Gemini API key with speech model access |
| OpenAI-compatible | HTTPS base URL such as `https://example.com/v1`, model ID and voice ID. Narr8 appends `/audio/speech`. HTTP is allowed for loopback servers. |

## Article detection in Automatic mode

<p align="center">
  <img src="assets/readme/connections.png" width="720" alt="Connections showing On Mac, ChatGPT and Claude options for identifying the main passage">
</p>

**Connections → Focus → On Mac** uses the layout and density of recognized text to find the article, keep its heading and skip surrounding controls. This is the default, including when ChatGPT Sound is the voice. Automatic mode reads the active window even if text is highlighted. For unusual layouts or a specific sentence, switch to **Selected Text**.

To have ChatGPT pick the passage, choose **Connections → Focus → ChatGPT** and sign in through the system browser. Eligible plans support [Responses API requests](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference) for selecting the main lines of text. You can pair Focus with any speech provider. The **OpenAI · API key** provider uses [separate API billing](https://help.openai.com/en/articles/9039756-managing-billing-for-chatgpt-and-the-api-platform).

Claude can select text through an Anthropic API key. [Anthropic restricts consumer subscription credentials](https://code.claude.com/docs/en/legal-and-compliance) in third-party apps. Narr8 never asks for a Claude password or uses Claude session cookies.

With a cloud Focus model, Narr8 sends recognized lines from the active window to that model. The model returns line numbers, and Narr8 reads the original lines. Selected Text, pasted text and voice previews skip Focus.

[Back to Narr8](../README.md)
