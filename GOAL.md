# Goal: chalk v1 on Sean's iPhone

Build chalk v1 as described in `SPEC.md`, following `CLAUDE.md` (design rules included), until every box below is checked. Work autonomously: when one step is blocked, note why under **Blocked** and move on to another. Check a box only when it has been verified (built, run, tested or screenshotted), not just written. Update this file and push after each milestone, so a fresh session can resume from it.

## Done when
### Server (`server/`, runs on nijika)
- [ ] Notes writer: `claude -p` on Sean's plan (signed-in Claude Code on nijika), with a prompt that keeps the lecture as the substance.
- [ ] Pairing: `python3 chalk.py pair` prints a short one-time code; the app trades URL + code for the token.
- [ ] `/api/info` reports whether Claude Code on the server is signed in, for onboarding.
- [ ] Ask about a class (chat answered from the transcript).
- [ ] Edit notes by instruction.
- [ ] Add material: a small supplementary update that keeps the user's edits.
- [ ] Study reviewer for a term or subject.
- [ ] toybox connector files the notes under the subject.
- [ ] Tests: `python -m unittest discover -s server` pass, using a fake engine and a fake claude.
- [ ] Deployed on nijika as a systemd --user service and reachable from the phone over HTTPS. Never touch the existing sos-* services or the Funnel on :443 beyond adding a path.

### iPhone app (`ios/`, SwiftUI, iOS 26, XcodeGen)
- [ ] CI (`.github/workflows/ios.yml`) builds an unsigned .ipa on a macOS runner with Xcode 26 and publishes it to a pre-release.
- [ ] CI runs the app in the simulator with demo data and uploads screenshots of Onboarding, Home, Start, Live, Class (notes + transcript), Subject and Settings/Dev.
- [ ] Onboarding: welcome, microphone, notifications, Whisper model download with progress, connect server (URL + pairing code), Claude status, first school year/subject/term. Steps are a modular list, so a paywall or account step can be added later.
- [ ] Home: school year > subject > term > classes, + bottom right, Settings top right, search, select and move.
- [ ] Recording: continuous capture that survives a locked screen, ~30 s pieces cut at quiet moments, compressed full recording kept.
- [ ] On-device WhisperKit transcription (multilingual turbo, Neural Engine), subject word list as the prompt; catches up if it falls behind.
- [ ] Live: animated transcript, timer, level, Mark, End, camera; Live Activity with timer, last line and Mark; silence prompt and auto-stop.
- [ ] Text pieces upload to the server with an offline queue; notes arrive and show; notification when ready.
- [ ] Class page: Notes/Transcript, tap to play, audio scrubber, ask, edit (words / direct / regenerate), fix transcript, mark, add material.
- [ ] Subject page with terms, word list, Study.
- [ ] Settings and dev mode (7 taps on the version): model/settings switcher, re-run, logs, server tools.

### On the phone
- [ ] Sean has sideloaded the .ipa with Sideloadly.
- [ ] A real test recording on the iPhone was transcribed on the device, including with the screen locked, and notes reached toybox.

## Not doing
- No signing in to a Claude account inside the app. Claude.ai sign-in only works in Anthropic's own apps and Claude Code, so the subscription is used through Claude Code signed in on nijika. The notes step is a module, so a store version can switch to an API key later.
- No paywall yet; onboarding and the notes provider stay modular so one can be added.

## Blocked
(nothing yet)

## Log
- 2026-12-16: spec, design rules, server skeleton, engines, connectors.
