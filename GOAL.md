# Goal: chalk v1 on Sean's iPhone

Build chalk v1 as described in `SPEC.md`, following `CLAUDE.md` (design rules included), until every box below is checked. Work autonomously: when one step is blocked, note why under **Blocked** and move on to another. Check a box only when it has been verified (built, run, tested or screenshotted), not just written. Update this file and push after each milestone, so a fresh session can resume from it.

## Done when
### Server (`server/`, runs on nijika)
- [x] Notes writer: `claude -p` on Sean's plan (signed-in Claude Code on nijika), with a prompt that keeps the lecture as the substance.
- [x] Pairing: `python3 chalk.py pair` prints a short one-time code; the app trades URL + code for the token.
- [x] `/api/info` reports whether Claude Code on the server is signed in, for onboarding.
- [x] Ask about a class (chat answered from the transcript).
- [x] Edit notes by instruction.
- [x] Add material: a small supplementary update that keeps the user's edits.
- [x] Study reviewer for a term or subject.
- [x] Notes prompt gives a short visible layer with details folded in toggles (verified with a real run).
- [ ] (after the app is done) toybox connector, optional, off by default, set up in Settings.
- [x] Tests: `python -m unittest discover -s server` pass, using a fake engine and a fake claude.
- [ ] Deployed on nijika as a systemd --user service and reachable from the phone over HTTPS. Never touch the existing sos-* services or the Funnel on :443 beyond adding a path.

### iPhone app (`ios/`, SwiftUI, iOS 26, XcodeGen)
- [ ] CI (`.github/workflows/ios.yml`) builds an unsigned .ipa on a macOS runner with Xcode 26 and publishes it to a pre-release.
- [ ] CI runs the app in the simulator with demo data and uploads screenshots of Onboarding, Home, Start, Live, Class (notes + transcript), Subject and Settings/Dev.
- [ ] Onboarding, plain words and no technical terms (it will be sold): welcome, microphone, notifications, downloading the transcription model with progress, linking notes by scanning a QR code (`chalk.py pair` shows it; skippable, transcripts still work), first school year/subject/term. No toybox step. Steps are a modular list, so a paywall or account step can be added later.
- [ ] Home: school year > subject > term > classes, + bottom right, Settings top right, search, select and move.
- [ ] Recording: continuous capture that survives a locked screen, ~30 s pieces cut at quiet moments, compressed full recording kept.
- [ ] On-device WhisperKit transcription (multilingual turbo, Neural Engine), subject word list as the prompt; catches up if it falls behind.
- [ ] Live: animated transcript, timer, level, Mark, End, camera; Live Activity with timer, last line and Mark; silence prompt and auto-stop.
- [ ] Text pieces upload to the server with an offline queue; notes arrive and show; notification when ready.
- [ ] Notes editor, Notion-level (SPEC "Notes format and editor"): every block type, / menu, format bar, turn into, indent/outdent, drag, fold/unfold, colours; reads and writes Notion-flavored Markdown losslessly; same editor for transcript fixes and Study. Highest priority after recording works.
- [ ] Class page: Notes/Transcript, tap to play, audio scrubber, ask, edit (words / direct / regenerate), fix transcript, mark, add material.
- [ ] Subject page with terms, word list, Study.
- [ ] Settings and dev mode (7 taps on the version): model/settings switcher, re-run, logs, server tools.

### On the phone
- [ ] Sean has sideloaded the .ipa with Sideloadly.
- [ ] A real test recording on the iPhone was transcribed on the device, including with the screen locked, and its notes appeared in the app.

## Not doing
- No signing in to a Claude account inside the app. Claude.ai sign-in only works in Anthropic's own apps and Claude Code, so the subscription is used through Claude Code signed in on nijika. The notes step is a module, so a store version can switch to an API key later.
- No paywall yet; onboarding and the notes provider stay modular so one can be added.

## Blocked
(nothing yet)

## Log
- 2026-12-16: spec, design rules, server skeleton, engines, connectors.
- 2026-12-16: server notes jobs (notes/edit/material/ask/study), pairing, tests pass; real claude -p run gives folded Notion-style notes. Next: iOS app (WhisperKit v1.1.1 API in its Sources/WhisperKit/Core).
