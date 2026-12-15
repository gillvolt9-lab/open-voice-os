# Open Voice OS specification

Not affiliated with the OpenVoiceOS project or with VoiceOS (voiceos.com), despite the similar names.

Open Voice OS is an independent, open-source macOS voice dictation and voice agent app. It was designed from the
publicly described behaviour of commercial voice assistants (mainly VoiceOS, voiceos.com, read 2026-12-14).
It shares no code, artwork, text or branding with them and is not affiliated with them.

"1 to 1" cannot be fully met: the reference product is closed source, runs hosted speech and language models,
and does not publish its default hotkeys, overlay states or dashboard layout. Every row says where it came from:
**P** = publicly documented behaviour, **I** = inferred (my design choice).

## Voice input
| Behaviour | Source | Open Voice OS |
|---|---|---|
| Hold the dictation key, speak, release to insert | P | either `⌘` by default (user choice); `fn` selectable |
| Double-tap for hands-free, one tap to finish | P | same |
| Very short accidental tap is ignored | P | under 0.25 s with no second tap |
| Escape cancels | P | same |
| Hands-free ends on a pause in speech | I | optional: after 2, 3, 5 or 8 quiet seconds |
| Recording length cap, with a warning a minute before | P | one hour by default; 1 to 240 minutes in Settings |
| Separate Agent Mode key, also double-tap hands-free | P | right `⌥` by default (I) |
| Choose your own modifier keys | P | ⌘ (either), fn, right ⌘, right ⌥, right ⌃ |
| Shortcuts such as ⌘C or ⌘-click never start a request | I | they cancel; the panel waits 0.3 s before showing |
| Silent mode: type instead of speak, text-only replies | user request | microphone off, nothing spoken |
| Pressing another key while holding cancels (key was a modifier) | I | same |
| Mouse-button triggers | P | middle, 4 or 5 |
| Draw on screen to build a prompt with numbered marks | P | "create prompt" or the menu; one marked screenshot |

## Dictation
| Behaviour | Source | Open Voice OS |
|---|---|---|
| Text goes into the focused app | P | paste, clipboard restored |
| Polish styles Raw, Light, Polished | P | Raw = as heard; Light = rules; Polished = language model |
| Filler words removed, grammar and format fixed | P | fillers removed for English only; grammar needs Polished |
| Lists only when clearly asked for | P | in the Polished prompt |
| Custom dictionary and replacements | P | yes, dictionary also biases recognition |
| 100+ languages | P | the languages macOS on-device dictation offers |
| Writing styles, memories, names found in pasted text | P | on the Memory and Dictionary pages |

## Edit and Agent
| Behaviour | Source | Open Voice OS |
|---|---|---|
| Select text, say how to change it | P | hold the agent key with text selected (I) |
| Questions answered in a card | P | yes |
| Actions are reviewed before they happen | P | confirmation card for anything that writes or sends |
| Reminders, calendar, mail, messages, notes, maps, apps, files, music, web | P | built-in macOS actions |
| Multi-step requests: look up, then answer or act | P | up to five steps; writes always reviewed |
| Schedules, recurring checks, background tasks, notifications | P | runs while Open Voice OS is open |
| Task switcher | P | `⌥`Tab, off by default |
| Insights share card | P | copied as an image |
| Transcribe an audio file | I | menu bar; on device, any length |
| "Scratch that" takes back the last dictation | I | agent key; sends ⌘Z to that app within two minutes |
| Export history | I | Markdown or CSV, formulas defused |
| Provider down: use the on-device model | I | on by default for hosted providers |
| Third-party integrations via MCP | P | stdio and HTTPS servers, `mcp.json`, presets (untested) |
| Integration builder | P | the model writes a small server; you read it before adding it |
| Hooks on transcript and tools | P | scripts in the hooks folder |
| Screen awareness with consent | P | off by default; on-device text recognition of the screen |
| Spoken answers, voice and speed | P | macOS system voices, off in silent mode |
| Web answers with cited sources | P | Wikipedia, SearXNG, Brave or Tavily |
| Google and Outlook accounts | P | through accounts added to macOS Calendar and Mail; other APIs through MCP |
| Custom widgets drawn by integrations, sharing by link | P | not built (settings can be copied) |

## App surfaces
| Surface | Source | Open Voice OS |
|---|---|---|
| Top-of-screen overlay: listening, processing, result, confirm | P (states I) | capsule under the menu bar |
| Menu bar item | I | status, open window, copy last, quit |
| Window: Home, History, Tasks, Insights, Dictionary, Memory, Integrations, Settings, Help | P (layout I) | sidebar window |
| Onboarding: permissions and practice | P (steps I) | microphone, Accessibility, fn key, try it |
| Insights: words, speed, time saved | P | yes; no percentile rank (needs a server) |

## Privacy
Speech recognition runs on the Mac. No account, no telemetry, no server of ours. History stays in
`~/Library/Application Support/Open Voice OS/` and can be turned off.

## Language model providers
Used by Polished dictation, Edit and Agent. Speech recognition never uses them.

| Provider | Key | Where your text goes |
|---|---|---|
| Apple on-device | none | stays on the Mac |
| Ollama | none | stays on the Mac |
| OpenRouter, NVIDIA, Google Gemini | your own | that provider |
| Custom OpenAI-compatible | optional | the address you enter |

Each key is stored in the macOS Keychain under its own provider, sent only to that provider over HTTPS, and
never written to settings files or history.

## Not in scope
Windows, iOS, accounts, billing, team features, a percentile rank against other users (needs a server),
and sharing data to train models.
