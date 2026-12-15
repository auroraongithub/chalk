# chalk

Sean's class recorder: an iPhone app that records a whole in-person lecture (90 min to 2+ h, phone locked and hidden, often plugged in), transcribes Taglish live **on the phone**, and turns it into study notes with his own Claude plan. Personal use first; maybe sold later (freemium), so keep it clean and modular. Owner: Sean (Windows PC, iPhone 16 Pro, Manila time, student at AdDU). Sibling project: toybox.os in `C:\Users\CEJA\Documents\sean-os` (read its CLAUDE.md for nijika, the sync server and the MCP).

**What the app does and every screen: read `SPEC.md` first.**

## Decisions (2026-12-16)
- **Transcription runs on the phone** (priority): WhisperKit (Core ML) with a multilingual model (large-v3 turbo class; never the English-only distil models, the lectures are Tagalog/English code-switching). Use `cpuAndNeuralEngine` compute units: iOS blocks GPU work in the background, and the phone is locked during class. This has to be checked on the real phone early. If live transcription can't keep up while locked, the recording is still saved and transcription catches up afterwards. The recording on the phone is always the source of truth.
- **Native iPhone UI first**: SwiftUI with iOS 26 Liquid Glass (`glassEffect`, glass toolbars/tab bar). Android gets its own native UI later (Compose); don't share UI code.
- **Recording**: one continuous AVAudioEngine capture with the background `audio` mode, cut into ~30 s pieces at a quiet moment (no gaps, no overlap needed). Pieces are 16 kHz mono.
- **Live text**: each transcribed piece is shown as it arrives, with smooth animations: words fade in, lines move into place, edits animate. Word-by-word streaming can come later on the same view.
- **Notes**: written after class by `claude -p` on Sean's plan, running on nijika (the 24/7 Linux laptop, no GPU). The phone sends text pieces there as it goes (`PUT /api/s/<id>/text/<n>`). The notes prompt focuses on what the lecture actually taught and what was stressed for exams; slides are optional and supplementary. Flashcards use `q :: a` lines, which toybox reads.
- **Priority (Dec 16)**: the in-app notes/transcript editor, Notion-level (see SPEC "Notes format and editor"); toybox and other connectors only after the app is done.
- **Connectors are modules**: toybox first (its MCP `write_page`, filed under the subject), then a Markdown folder (Obsidian vault), then Notion, etc. Notes are plain Markdown with a small header, so any app can import them. Never lock notes inside the app.
- Server engines (Groq whisper-large-v3-turbo, faster-whisper on the PC's 4070, fake for tests) stay as a fallback behind the same interface.
- Building on Windows: iOS builds only on GitHub Actions macOS runners with Xcode 26, producing an unsigned .ipa that Sean sideloads with Sideloadly. Same pattern as `sean-os/.github/workflows/ios-app.yml`. Project generated with XcodeGen.

## State
- `server/chalk.py` written (stdlib Python): sessions on disk under `data/sessions/<id>`, audio pieces `PUT /api/s/<id>/chunk/<n>` (server engine) or text pieces `PUT /api/s/<id>/text/<n>` (phone), `POST .../end` -> notes -> auto-send to connectors, `PUT .../notes` (edits), `POST .../send`, `.../redo`, `.../meta`; bearer token in `server/token.txt`. Not run yet.
- Still to write: `server/engines/` (make(), groq, local faster-whisper, fake), `server/connectors/` (make_all(), toybox via MCP JSON-RPC `tools/call write_page` with mode replace, folder), `server/notes/writer.py` + prompt (claude -p with `--safe-mode --restricted --strict-mcp-config --disable-slash-commands --no-session-persistence --tools ""`, API-key env vars stripped, as in sean-os `server/ai_cli.py`), `server/config.example.json`.
- Then the SwiftUI app in `ios/` (XcodeGen project.yml, WhisperKit via SPM, model downloaded on first launch), and the CI workflow. A GitHub repo for CI doesn't exist yet: ask Sean before creating or pushing one.

## Design rules
- Look like a stock iPhone app: system components (List, NavigationStack, toolbar, sheets, menus, swipe actions), SF Symbols, system fonts and colors, and the Liquid Glass that iOS 26 applies on its own. No custom theme, gradients, cards, illustrations or decorative flair until Sean asks for it.
- Never overdesign. Keep screens simple and close to what Apple's own apps (Voice Memos, Notes) do.
- Short plain descriptions are fine where they help (a few words, like iOS Settings footers). No slogans, taglines, catchy one-liners or marketing prose.
- Animations stay native and subtle (default SwiftUI transitions; the live transcript's word fade-in and line moves).

## Working style
- Concise replies, prose over bullets. No AI/Claude/Codex mentions in code, commits or branch names. Commits: short lowercase.
- Show screenshots of finished UI (the iphone MCP can drive his real phone once the app is sideloaded). Show design changes and wait for an ok before pushing.
- Never print secrets (tokens, keys) into chat or files.
