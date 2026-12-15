# Goal: chalk v1 on Sean's iPhone

Build chalk as described in `SPEC.md`, one milestone at a time,, following `CLAUDE.md` (design rules included), until every box below is checked. Work autonomously: when one step is blocked, note why under **Blocked** and move on to another. Check a box only when it has been verified (built, run, tested or screenshotted), not just written. Update this file and push after each milestone, so a fresh session can resume from it.

## Milestone 1: working on the iPhone
Nothing on nijika, no toybox. Everything runs on the phone.
- [ ] CI (`.github/workflows/ios.yml`) builds an unsigned .ipa on a macOS runner with Xcode 26 and publishes it to a pre-release.
- [ ] CI runs the app in the simulator with demo data and uploads screenshots of every screen below.
- [ ] Onboarding in plain words: welcome, microphone, notifications, downloading the transcription model with progress, first school year/subject/term. Steps are a modular list (a notes-linking or paywall step slots in later).
- [ ] Home: school year > subject > term > classes, + bottom right, Settings top right, search.
- [ ] Start: pick subject and term, Start.
- [ ] Recording: one continuous capture that keeps going with the screen locked, ~30 s pieces cut at quiet moments, compressed full recording kept on the phone.
- [ ] On-device WhisperKit transcription (multilingual turbo, Neural Engine), subject word list as the prompt; catches up after class if it falls behind.
- [ ] Live: transcript with word fade-in, timer, level, Mark, End; Live Activity with timer, last line and Mark.
- [ ] Class page: transcript with tap-to-play and an audio scrubber, edit/fix lines, marks shown.
- [ ] Settings: transcription model, storage, version (7 taps = dev mode with model/piece settings and logs).
- [ ] Sean has sideloaded the .ipa with Sideloadly, and a test recording was transcribed on the phone with the screen locked.

## Milestone 2: notes
- [ ] Notion-level notes editor (SPEC "Notes format and editor"), reading and writing Notion-flavored Markdown losslessly; also used for the transcript and Study.
- [ ] Notes made with Sean's Claude plan through the server (`server/`, done and tested), first run on the PC; linking by QR in onboarding and Settings, skippable.
- [ ] Class page: Notes/Transcript switcher, ask, edit by words, regenerate, add material, camera photos.
- [ ] Subject page with terms, word list, Study.

## Milestone 3: later (not part of the current goal; don't touch nijika or toybox)
- [ ] Server deployed on nijika.
- [ ] toybox connector (optional, off by default), then Obsidian folder and Notion.

## Server status (`server/`)
Done and tested: notes writer with `claude -p`, pairing, info with Claude status, ask, edit, material, study, folded Notion-style notes prompt (verified with a real run), unit tests.

## Not doing
- No signing in to a Claude account inside the app. Claude.ai sign-in only works in Anthropic's own apps and Claude Code, so the subscription is used through Claude Code signed in on nijika. The notes step is a module, so a store version can switch to an API key later.
- No paywall yet; onboarding and the notes provider stay modular so one can be added.

## Needs Sean
Things only Sean can do (sideloading, a test recording on the phone, anything on nijika). Prepare everything for them, list the exact steps here, and carry on with the rest.

## Blocked
(nothing yet)

## Log
- 2026-12-16: spec, design rules, server skeleton, engines, connectors.
- 2026-12-16: server notes jobs (notes/edit/material/ask/study), pairing, tests pass; real claude -p run gives folded Notion-style notes. Next: iOS app (WhisperKit v1.1.1 API in its Sources/WhisperKit/Core).
