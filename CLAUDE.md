# chalk

Sean's class recorder: an iPhone app that records a whole in-person lecture (90 min to 2+ h, phone locked and hidden, often plugged in), transcribes Taglish live **on the phone**, and turns it into study notes with his own Claude plan. Personal use first; maybe sold later (freemium), so keep it clean and modular. Owner: Sean (Windows PC, iPhone 16 Pro, Manila time, student at AdDU). Sibling project: toybox.os in `C:\Users\CEJA\Documents\sean-os` (read its CLAUDE.md for nijika, the sync server and the MCP).

**What the app does and every screen: read `SPEC.md` first. Where the code is and the server API: `docs/code-map.md`.**

## Decisions (2026-12-16)
- **Transcription runs on the phone** (priority): WhisperKit (Core ML) with a multilingual model (large-v3 turbo class; never the English-only distil models, the lectures are Tagalog/English code-switching). Use `cpuAndNeuralEngine` compute units: iOS blocks GPU work in the background, and the phone is locked during class. This has to be checked on the real phone early. If live transcription can't keep up while locked, the recording is still saved and transcription catches up afterwards. The recording on the phone is always the source of truth.
- **Native iPhone UI first**: SwiftUI with iOS 26 Liquid Glass (`glassEffect`, glass toolbars/tab bar). Android gets its own native UI later (Compose); don't share UI code.
- **Recording**: one continuous AVAudioEngine capture with the background `audio` mode, cut into ~30 s pieces at a quiet moment (no gaps, no overlap needed). Pieces are 16 kHz mono.
- **Live text**: each transcribed piece is shown as it arrives, with smooth animations: words fade in, lines move into place, edits animate. Word-by-word streaming can come later on the same view.
- **Notes**: written after class by `claude -p` on Sean's plan, running on nijika (the 24/7 Linux laptop, no GPU). The phone sends text pieces there as it goes (`PUT /api/s/<id>/text/<n>`). The notes prompt focuses on what the lecture actually taught and what was stressed for exams; slides are optional and supplementary. Flashcards use `q :: a` lines, which toybox reads.
- **Priority (Dec 16)**: the in-app notes/transcript editor, Notion-level (see SPEC "Notes format and editor"); toybox and other connectors only after the app is done.
- **Connectors are modules**: toybox first (its MCP `write_page`, filed under the subject), then a Markdown folder (Obsidian vault), then Notion, etc. Notes are plain Markdown with a small header, so any app can import them. Never lock notes inside the app.
- Groq when online (Sean, 2026-12-16): the phone sends each piece to Groq whisper-large-v3-turbo itself when it has a key (`GROQ_API_KEY` in `server/.env`, handed to the linked phone by `GET /api/transcribe`), and falls back to WhisperKit on any failure or offline. The recording stays on the phone either way.
- Server engines (Groq whisper-large-v3-turbo, faster-whisper on the PC's 4070, fake for tests) stay as a fallback behind the same interface.
- Building on Windows: iOS builds only on GitHub Actions macOS runners with Xcode 26, producing an unsigned .ipa that Sean sideloads with Sideloadly. Same pattern as `sean-os/.github/workflows/ios-app.yml`. Project generated with XcodeGen.

## State
- Milestones 1 and 2 built and verified in CI; see `GOAL.md` (what's verified, Needs Sean steps, known limits, log).
- iOS: `ios/` (XcodeGen `project.yml`, SwiftUI, WhisperKit 1.1.1). CI: `.github/workflows/ios.yml` on macos-15 + Xcode 26: build, unit tests, demo screenshots (`-demo -screen <name>`), unsigned .ipa to the `latest` release, WhisperKit Taglish check (`ios/WhisperCheck`).
- WhisperKit prompt tokens blank Taglish output with large-v3 turbo, so the engine sends no prompt by default.
- Server: `server/` runs on nijika (Sean's call, 2026-12-16): `~/chalk-server`, systemd user unit `chalk`, port 8795; deploy with `bash server/deploy.sh` (host in gitignored `server/deploy.local.sh`), link a phone with `server/link-remote.ps1`. Still runs on the PC as a fallback (`start.ps1`, `link.ps1`). Tests: `test_chalk.py`, `e2e_phone.py [url]` (`CHALK_TOKEN_FILE` for a remote token). No connectors on by default. Toybox stays untouched.

## Design rules
- **Changing (Sean, 2026-12-16):** the stock look was a starting layout. Sean wants a distinctive, presentable look he could sell, not a copy of Apple Notes. Design it first (Figma or mockups), get his ok, then build it. The rules below hold until that design replaces them; native components and Liquid Glass stay the base.
- Look like a stock iPhone app: system components (List, NavigationStack, toolbar, sheets, menus, swipe actions), SF Symbols, system fonts and colors, and the Liquid Glass that iOS 26 applies on its own. No custom theme, gradients, cards, illustrations or decorative flair until Sean asks for it.
- Never overdesign. Keep screens simple and close to what Apple's own apps (Voice Memos, Notes) do.
- Short plain descriptions are fine where they help (a few words, like iOS Settings footers). No slogans, taglines, catchy one-liners or marketing prose.
- Animations stay native and subtle (default SwiftUI transitions; the live transcript's word fade-in and line moves).

## Working style
- Concise replies, prose over bullets. No AI/Claude/Codex mentions in code, commits or branch names. Commits: short lowercase.
- Show screenshots of finished UI (the iphone MCP can drive his real phone once the app is sideloaded). Show design changes and wait for an ok before pushing.
- Never print secrets (tokens, keys) into chat or files.
