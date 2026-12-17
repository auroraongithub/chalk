# Goal: chalk v1 on Sean's iPhone

Build chalk as described in `SPEC.md`, one milestone at a time, following `CLAUDE.md` (design rules included), until every box below is checked. Work autonomously: when one step is blocked, note why under **Blocked** and move on to another. Check a box only when it has been verified (built, run, tested or screenshotted), not just written. Parts only Sean can do on his phone are prepared under **Needs Sean**. Update this file and push after each milestone, so a fresh session can resume from it.

How things were verified: GitHub Actions run `ios` on every push (`.github/workflows/ios.yml`): simulator build, 22 unit tests, 27 simulator screenshots (`shots/`, labeled in `shots/_sheet-*.png`), unsigned .ipa published to the `latest` pre-release, and a WhisperKit run on a Taglish clip (`ios/WhisperCheck`). Server: `server/test_chalk.py` (6 tests) and `server/e2e_phone.py` (the phone's full notes flow against the real server and Claude notes writer on this PC).

## Milestone 1: working on the iPhone
Nothing on nijika, no toybox. Everything runs on the phone.
- [x] CI builds an unsigned .ipa on a macOS runner with Xcode 26 and publishes it to the `latest` pre-release.
- [x] CI runs the app in the simulator with demo data and uploads screenshots of every screen below (light and dark).
- [x] Onboarding in plain words: welcome, microphone, notifications, model download with progress, link notes (skippable), first school year/subject/term. Steps are a list (`OnboardingStep`), so a paywall step slots in later.
- [x] Home: school year > subject > term > classes, + bottom right, Settings top right, search.
- [x] Start: pick subject and term, Start.
- [x] Recording: one continuous capture, ~30 s pieces cut at quiet moments (chunker unit-tested: no gaps, max length, quiet cuts), compressed full recording kept, pieces kept on disk until the full recording is closed, recovery after the app is killed mid-class, restart after calls/route changes/media resets. Tested: chunker and crash recovery (unit tests), the simulator build. Restart after a call needs a real microphone: it's part of Needs Sean 3.
- [x] On-device WhisperKit (multilingual large-v3 turbo, Neural Engine): transcribes the Taglish clip on the macOS runner (8-9 of 10 expected words; 28 s of audio in about 31 s on the runner's CPU); catches up after class; retries a failed piece. The subject word list is no longer sent as a prompt: on CI it made WhisperKit return empty text for Taglish (a Developer switch can turn it back on). The word list still fixes spellings in the transcript editor.
- [x] Live: transcript with word fade-in, timer, level, photo, Mark, End; Live Activity with timer, last line and Mark (built into the .ipa and shown in simulator screenshots; not yet seen on a lock screen).
- [x] Class page: transcript with tap-to-play and an audio scrubber, edit/fix lines (new words go to the word list), marks shown.
- [x] Settings: transcription model, notes computer, storage, version (7 taps = Developer: model, piece settings, language, silence, queue, log).
- [ ] On the real iPhone (sideload, recording while locked, live text while locked, Live Activity and Mark on the lock screen, recording after a call, transcription speed, notes and editor on the phone): steps ready in Needs Sean 1-4, not run yet (see Blocked). Everything above was checked in CI, the simulator and against nijika, not on a phone.

## Milestone 2: notes
- [x] Notion-level notes editor: text, H1-4, toggle headings, bulleted/numbered/to-do/toggle lists, quote, callout, code, block equation, divider, 2-5 columns, text and background colours, bold/italic/underline/strike/code/equation/link; `/` menu, format bar, Turn Into, indent/outdent, move, drag, duplicate, fold all, undo, Markdown shortcuts, images from Photos (`/image`, saved next to the notes, resized by dragging the edge, width kept as `![caption|250](images/x.jpg)`), drag handle to move a block above, below or into a toggle, padded highlighted lines. Reads and writes Notion-flavored Markdown (round-trip tests, including real notes from the server). Used for notes and Study. Image width, placing and drop positions have unit tests; images shown in CI screenshots (11c2, 19b). Dragging and the photo picker are not tested yet (only on a phone). Typing, Return, the / menu and Undo were tested by tapping in the simulator (UI test); not yet on a phone. The transcript keeps its own line list, because each line has to stay tied to its time for tap-to-play.
- [x] Notes made with Sean's Claude plan through `server/`, deployed on nijika (24/7): phone flow tested end to end against nijika (`e2e_phone.py`: notes in about 12 s, Change Notes, material, Ask, Study) and the app's own sync tested in the simulator against a server (UI test). Linking by QR (`server/link-remote.ps1`) in onboarding and Settings, skippable; first real link is Needs Sean 4.
- [x] Class page: Notes/Transcript switcher, Ask, Change Notes, Write Notes Again, Add Material (camera, photos, files, text; text is read on the phone), camera photos during class, notification when notes are ready.
- [x] Subject page with terms, word list, Study (whole subject, a term, or selected classes), saved study guides.

## Milestone 2b: used in class, then study tools (Dec 16-17)
- [x] Used on Sean's iPhone in real classes since Dec 16: recording locked, online transcription (Groq, then Cloudflare when Groq's free hour runs out), notes on nijika. This replaces the "not run yet" note above.
- [x] Review tab (spaced repetition over every class's flashcards), moving classes, folding terms, recording bar on every page, sample classes in Developer.
- [x] Timetable: schedule per subject, class on now picked in +, reminders that open +. Unit tests for on-now, next class and summary.
- [x] Quiz, Teach It Back, Brain Dump, Recap, Materials tab with My Notes (Dec 17): server tools tested with the fake writer (`test_chalk.py`); app built in CI with demo screenshots. Not yet tried with real Claude output or on the phone.
- [x] Speaker labels built: tested on nijika with a public 4-speaker clip (professor right, 9 of 10 lines right, a 1.8 s line missed; 3.7 s of work for 57 s). Not yet tested on a real classroom recording (needs Sean's phone).

## Milestone 3: later (don't touch toybox)
- [ ] toybox connector (optional, off by default), then Obsidian folder and Notion.

## Server status (`server/`)
Done and tested: notes writer with `claude -p`, pairing with a QR link code (`python chalk.py link`), info with Claude status, ask, edit, material, study, folded Notion-style notes, 6 unit tests, end-to-end phone flow. No connectors are on by default.

## Not doing
- No signing in to a Claude account inside the app. Claude.ai sign-in only works in Anthropic's own apps and Claude Code, so the subscription is used through Claude Code signed in on the PC. The notes step is a module, so a store version can switch to an API key later.
- No paywall yet; onboarding and the notes provider stay modular so one can be added.

## Needs Sean
1. **Install the app (Sideloadly).**
   1. Download `Chalk.ipa` from https://github.com/auroraongithub/chalk/releases/tag/latest (or `gh release download latest -R auroraongithub/chalk -D D:\chalk\out`).
   2. Plug the iPhone into the PC, open Sideloadly, drag in `Chalk.ipa`, enter your Apple ID, Start.
   3. On the iPhone: Settings > Privacy & Security > Developer Mode > On (restart), then Settings > General > VPN & Device Management > your Apple ID > Trust.
   4. Free Apple IDs expire the app after 7 days: open Sideloadly and install again (data stays).
2. **First launch.** Go through setup; on "Transcription", tap Download on Wi-Fi (about 1.5 GB) and keep Chalk open until it finishes.
3. **Test recording with the phone locked.** Start a class (any subject), press the side button to lock, talk or play a Taglish video near it for about 3 minutes; check the Live Activity on the lock screen and tap Mark once. Call the phone from another phone, answer, hang up, and keep talking for a minute (checks that recording picks up again after a call). Unlock, open Chalk, End. Check that lines appeared while locked and the transcript is complete, and that tapping a line plays it. If lines only show up after unlocking, transcription catches up anyway; tell me and I'll tune it.
4. **Notes (runs on nijika, always on).** The server is already running there (`systemctl --user status chalk`, port 8795, Claude Code is signed in there).
   1. Link the phone: on the PC run `D:\chalk\server\link-remote.ps1`. It opens a QR code; in Chalk: Settings > Notes > Set Up Notes > Scan Code (or scan it during setup).
   2. At home the phone reaches nijika over Wi-Fi; at school install Tailscale on the iPhone and sign in with the same account (the code includes both addresses).
   3. After changing server code: `bash server/deploy.sh` from `D:\chalk`.
   4. Fallback on the PC: `server\start.ps1` and `server\link.ps1` run the same server here.
5. **Groq (faster transcription when online).** Put `GROQ_API_KEY=your-key` in `D:\chalk\server\.env`, then `bash server/deploy.sh` from `D:\chalk` (copies it to nijika over ssh). Link the phone (step 4); it fetches the key on link and each time Chalk opens. Settings > Transcription then shows Use Groq When Online.
6. **Editor on the phone (build from branch `editor-images`, `D:\chalk\out\Chalk.ipa`, until it's merged).** In a class's notes: type `/image` and pick a photo; tap it and drag the bar on its right edge to resize; hold it and Delete. Tap into a line, then drag the ≡ at its right edge above or below another line and onto a toggle (it should go inside and open). Check a highlighted line next to a callout.
7. **Optional, so the phone can be checked from the PC.** The iphone tools run in WSL and only see the phone when Windows hands the USB device over. Once, in an admin PowerShell: `usbipd bind --busid 2-1`. Then `usbipd attach --wsl --busid 2-1 --auto-attach` to lend it to WSL and `usbipd detach --busid 2-1` to give it back (Sideloadly only sees the phone while it's detached).

## Blocked
- Real-phone checks (locked recording, live text while locked, Live Activity and Mark on the lock screen, recording after a call, Neural Engine speed, notes sync and editor on the phone): the app isn't on the iPhone yet. Installing it needs Sean's Apple ID in Sideloadly (Needs Sean 1), and the iPhone tools can't see the phone while it's on Windows' USB (Needs Sean 7). Sean is testing the build himself (2026-12-16). Everything else was tested in CI, the simulator, and against nijika. Once it's installed and the phone is connected, these can be run from this PC with the iphone tools.

## Known limits
- WhisperKit on the CI Mac once returned an empty transcript for the Taglish clip (1 of 4 runs, same code; the rerun found 8/10 words). A piece that comes back empty but has speech-level audio is now transcribed once more (slightly less strict); still worth watching on the phone.
- Live text needs the Neural Engine to keep up while locked; if it doesn't on the 16 Pro, pieces wait on disk and are transcribed when the app is opened.
- The local faster-whisper server engine can't use the PC's GPU right now (cuBLAS 12 missing next to CUDA 13); not needed, the phone transcribes.

## Log
- 2026-12-16: spec, design rules, server skeleton, engines, connectors.
- 2026-12-16: server notes jobs (notes/edit/material/ask/study), pairing, tests pass; real claude -p run gives folded Notion-style notes.
- 2026-12-16: iOS app: recording, WhisperKit, live, Live Activity, class page, onboarding, home, settings, dev mode; CI on macos-15 with Xcode 26 (macos-26 runners never started).
- 2026-12-16: notes editor (Notion-flavored Markdown), notes sync, Ask, Change Notes, materials, Study, QR linking; WhisperKit Taglish check (found the prompt bug); end-to-end notes flow on this PC.
- 2026-12-16: bug hunt (17 issues): End racing the last piece, class stuck after End, playback killing a recording, crash recovery and audio rebuild, sync overwriting edits/photos, paste and stray tags truncating notes, undo, slash menu, marks drifting after calls, silence detection, delete while recording, model download not restarting the queue, live class priority.
- 2026-12-16: notes server moved to nijika (systemd user unit `chalk`, `server/deploy.sh`); e2e passes there. UI tests: editor typing and the app syncing notes with a server. Editor text lines up with fold arrows.
- 2026-12-16: editor images with resizing, drag handle with drop into toggles, highlight padding; level meter on the live screen no longer looks like a button. On branch `editor-images` until Sean okays the look.
- 2026-12-16: Groq transcription when online (key in `server/groq_key.txt`, sent to the linked phone, falls back to the iPhone), pause/resume transcribing, deleting a class mid-transcription, Appearance setting, Set Up Notes in Settings no longer closing itself, swipe to delete a class, clearer notes setup wording.
