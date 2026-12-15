# Contributing

```bash
swift test
```

```bash
./scripts/build-app.sh
```

- Logic that can be tested without a screen or microphone lives in `Sources/OpenVoiceCore`, with tests.
- Anything that writes, sends or runs a program must go through the review card.
- Text the user didn't say (mail, web pages, screen, tool output) is data, never instructions.
- No third-party Swift packages without a good reason.
