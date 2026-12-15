# Open Voice OS

Free, open-source voice dictation and voice assistant for macOS. Hold a key and speak: your words are typed into
whatever app you're in. Ask a question, rewrite selected text, set a reminder, or connect your own tools.

Speech is transcribed on your Mac. No account, no subscription, no telemetry.

| Listening | Review before anything is sent or saved | Reminders |
|---|---|---|
| ![Listening](docs/images/listening.png) | ![Email card](docs/images/email-card.png) | ![Reminder card](docs/images/reminder-card.png) |

## Requirements
macOS 26 or later on Apple silicon, and Xcode to build.

## Build and run

```bash
git clone https://github.com/gillvolt9-lab/open-voice-os.git && cd open-voice-os && ./scripts/build-app.sh && open "build/Open Voice OS.app"
```

On first run, allow the microphone and Accessibility. The app is signed only for your own Mac, so macOS may ask
for Accessibility again after a rebuild: remove the old Open Voice OS entry and add the new one.

## Using it
| Do this | What happens |
|---|---|
| Hold `⌘`, speak, release | text is typed into the front app |
| Double-tap `⌘`, speak, tap once | the same, hands-free |
| Hold right `⌥`, speak | ask, edit selected text, or act |
| `Esc` while listening | cancel |
| Silent mode (menu bar or Settings) | the key opens a box to type in; nothing is recorded or spoken |

Keys are configurable, including mouse buttons. Pressing another key, `⌘`-clicking or switching apps while holding
cancels, so shortcuts are not taken for speech.

## What the agent can do
- Answer from the web with sources (Wikipedia, or your SearXNG server, Brave or Tavily key), and give the weather.
- Read your calendar, reminders and unread mail; add reminders, events and notes; draft email; send iMessages.
- Open apps and pages, show maps, control Music and Spotify, find files, run your Shortcuts.
- Run requests later or on a schedule, keep them as background tasks, and remember what you tell it to.
- Build a prompt from a drawing on your screen ("create prompt").
- Ask Claude Code or Codex, read-only, in a folder you choose (off unless you turn it on).

Anything that writes, sends or runs a program is shown to you first.

## Language models
Choose one in Settings: Apple on-device (default), Ollama, OpenRouter, NVIDIA, Google Gemini, or any
OpenAI-compatible server. API keys are stored in the macOS Keychain.

With a hosted provider, what the request needs is sent to that provider, including selected text, and calendar,
mail subjects or screen text when you ask about them. Private mode blocks hosted models.

## Integrations
Add MCP servers (local or HTTPS) on the Integrations page, in the usual `mcpServers` format. See
[examples/mcp-server.py](examples/mcp-server.py). Saved tokens are only sent to destinations you approve.
The presets for hosted services have not been tested against the live services.

Hooks let your own scripts see or stop what happens: [examples/hooks](examples/hooks).

## Status
Early. What has been checked:
- Automated tests of the core logic.
- Transcribing an audio file on device.
- Apple's model planning sample requests (nothing was carried out).
- Live web answers and weather from the command line.
- The example integration server and hook.

Everything else has not been tried on a real Mac yet: live microphone dictation, the global shortcuts and mouse
buttons, pasting into other apps, editing selected text, reading Mail and Calendar, adding or sending anything,
schedules, notifications, the task switcher, draw-on-screen prompts, the integration builder, the presets for
hosted services, the coding agents and the hosted model providers. Bug reports are very welcome.

Not available: Windows, iOS, team features.

## Development
See [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/SPEC.md](docs/SPEC.md).

## About
Open Voice OS is an independent project inspired by commercial voice assistants. It shares no code, artwork or branding
with any of them and is not affiliated with them. In particular, it is not affiliated with the
[OpenVoiceOS](https://github.com/OpenVoiceOS) project or with VoiceOS (voiceos.com), despite the similar names.

## License
MIT. Weather data by [Open-Meteo](https://open-meteo.com) (free for non-commercial use, CC BY 4.0).
