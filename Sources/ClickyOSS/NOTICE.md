# Clicky upstream notice

Clicky by Farza comes from [farzaa/clicky](https://github.com/farzaa/clicky) at commit `e71105ce091d71dff4d89cf5d8d37ea1df460961`.
The upstream MIT license and copyright notice are in [LICENSE](LICENSE).

The import contains the 22 Swift files from `leanring-buddy/`. All other upstream files were excluded except the verbatim license. This includes the Xcode project, asset catalog, bundled media, screenshots, and Cloudflare Worker. At this revision, the Swift sources draw the status-item icon in code and use SF Symbols in the panel. They contain no crash reporter integration.

| File | Local change and reason |
| --- | --- |
| `Package.swift` | Add the independent SwiftPM executable and link its permission metadata into the binary. |
| `Sources/ClickyOSS/Info.plist` | Add standalone bundle identity, menu-bar activation, and macOS permission descriptions. |
| `Sources/ClickyOSS/ClickyAPIConfiguration.swift` | Add Worker routing and opt-in direct request construction, with environment and Keychain credentials. |
| `Sources/ClickyOSS/Shims.swift` | Add no-op telemetry and updater calls with no SDKs or network requests. |
| `Sources/ClickyOSS/ClickyAnalytics.swift` | Omit the hardcoded PostHog credential and route tracking calls to the no-op shim. |
| `Sources/ClickyOSS/leanring_buddyApp.swift` | Use accessory activation from the executable, skip login-item registration, and replace Sparkle with the no-op updater. |
| `Sources/ClickyOSS/CompanionManager.swift` | Remove email submission and create Claude and ElevenLabs clients that use the shared routing configuration. |
| `Sources/ClickyOSS/CompanionPanelView.swift` | Remove the email form and let users start onboarding as soon as permissions are ready. |
| `Sources/ClickyOSS/ClaudeAPI.swift` | Use shared chat routing, keep TLS warmup for a configured Worker, and report HTTP failures without response bodies. |
| `Sources/ClickyOSS/ElevenLabsTTSClient.swift` | Use shared TTS routing and report HTTP failures without response bodies. |
| `Sources/ClickyOSS/AssemblyAIStreamingTranscriptionProvider.swift` | Use shared token routing, keep the API key off the websocket, omit token and remote error text from logs, and register the readiness continuation before opening the socket. |
| `Sources/ClickyOSS/NOTICE.md` | Record upstream provenance, exclusions, and local changes. |
| `docs/clicky-oss.md` | Document startup, configuration, the source inventory, and differences from ORE. |

The remaining 15 upstream Swift files are byte-identical.
