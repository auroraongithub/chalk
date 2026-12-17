# Code map

Where things live. What the app does is in `SPEC.md`; what's verified and what's left is in `GOAL.md`.

## iPhone app (`ios/Chalk`, SwiftUI, iOS 26)
Generated with XcodeGen from `ios/project.yml`; built only on GitHub Actions (macOS, Xcode 26).

| Folder | What's in it |
|---|---|
| `App/` | `ChalkApp` (app entry, notification taps via `AppRouter`, theme), `Demo` (fake data for `-demo -screen <name>` screenshots), `SampleData` (Developer: add/remove sample classes), `Shortcuts` |
| `Model/` | SwiftData models (`SchoolYear > Subject > Term > Lecture`), `LectureFiles` (a class's folder on disk: audio, pieces, notes, chats, materials), `Timetable` (weekly schedule, class on now, reminders), `Transcript` |
| `Recording/` | `RecordingSession` (one continuous capture, ~30 s pieces cut at quiet moments, Live Activity, end of class), `Recorder`, `Recovery` (after the app is killed mid-class), `Waveform`, audio join/decode |
| `Transcription/` | `TranscriptionService` (queue, parallel pieces, slow-connection fallback), engines: `GroqEngine`, `CloudflareEngine`, `WhisperEngine` (WhisperKit) |
| `Notes/` | `NotesServer` (link + HTTP client), `NotesSync` (pushes text, polls notes, study tools), `NotesPane` (notes tab, Ask and Teach It Back), `QuizView`, `BrainDumpView`, `Recap` (script + spoken player), `Materials` / `MaterialsPane` (added material, My Notes), `StudyView` (study guides, subject Study page), `Export`, `LinkView` |
| `Editor/` | The Notion-style block editor: `EditorDocument` (blocks), `NotionMD` (Markdown in/out), `NotesEditor`, `BlockTextView`, `InlineMD`, `ImageBlock`, `FlashcardsView` |
| `Review/` | `ReviewStore` (spaced repetition, cards parsed from notes, adding cards), `ReviewView` (Review tab, practice, card list) |
| `Screens/` | `MainView` (tabs, recording bar, sheets), `HomeView`, `SubjectView`, `ScheduleView`, `LectureView` (class page, player, recap bar), `LiveView`, `StartSheet` (+), `SettingsView`, `OnboardingView` |

Also: `ios/ChalkWidgets` (the Live Activity), `ios/Shared` (code the app and the widget share), `ios/WhisperCheck` (CI check that WhisperKit transcribes a Taglish clip).

Tests: `ios/ChalkTests` (chunker, recovery, Markdown round trips, editor, timetable, ...), UI tests in `ios/ChalkUITests`. Demo screenshots: the `shot` list in `.github/workflows/ios.yml`.

## Notes server (`server/`, Python, no dependencies beyond `requirements.txt`)
Runs on nijika (`~/chalk-server`, systemd user unit `chalk`, port 8795). Deploy: `bash server/deploy.sh`.

| File | What's in it |
|---|---|
| `chalk.py` | HTTP API, pairing, sessions on disk (`data/sessions/<id>/`), the worker that writes notes after End, jobs |
| `diarize.py` | Speakers: one voice fingerprint per transcript line (CAM++ via sherpa-onnx), grouped by similarity. Runs in its own venv `~/chalk-diar` (models in `~/chalk-diar/models`), about 3 minutes per 90-minute class |
| `notes/prompts.py` | The notes, edit, material, ask and study prompts |
| `notes/writer.py` | Notes, edits, materials, ask, study guides |
| `notes/tools.py` | Study tools: quiz, grading, brain dump check, Teach It Back, recap script |
| `notes/providers.py` | Who writes: `claude_cli` (`claude -p` on Sean's plan) or `fake` (tests) |
| `engines/` | Server-side transcription fallbacks (Groq, faster-whisper, fake) |
| `connectors/` | Off by default: toybox, Markdown folder |
| `test_chalk.py` | End-to-end test with the fake writer: `python -m pytest -q server/test_chalk.py` |
| `e2e_phone.py` | The phone's flow against a running server: `python server/e2e_phone.py <url>` |

### API (all under `/api/`, `Authorization: Bearer <token>` except ping and pair)
| Call | Does |
|---|---|
| `GET ping`, `POST pair` | Find the server; trade the one-time code for a token |
| `GET info`, `GET transcribe` | Status; the transcription keys for the linked phone |
| `GET s`, `POST s` | List classes; create one |
| `GET s/<id>` | Meta, transcript pieces (`?since=n`), notes |
| `PUT s/<id>/text/<n>` | A transcribed piece from the phone |
| `PUT s/<id>/recording` | The whole recording; starts speaker labeling (`speakers` in `GET s/<id>`) |
| `PUT s/<id>/chunk/<n>` | A piece's audio, for server-side transcription |
| `POST s/<id>/end`, `redo`, `marks`, `meta`, `delete`, `send` | End class; write notes again; marks; term and word list; delete; send to connectors |
| `PUT s/<id>/notes` | Notes edited on the phone |
| `POST s/<id>/edit`, `material`, `ask` | Change notes in words; add material; ask about a class |
| `POST ask`, `POST study`, `GET/DELETE study/<job>` | Ask across classes; make a study guide |
| `POST tool/<kind>` | `quiz`, `dump`, `recap` start a job (`{"id"}`); `grade`, `teach`, `teach_end` answer right away. Body: `ids`, `subject`, plus `count`/`focus`, `text`/`topic`, `style`, `q`/`model`/`answer`, `history` |
| `GET job/<id>` | `{"state": "working" | "ready" | "failed", "result"}` |

## CI (`.github/workflows/`)
- `ipa.yml`: on every push, builds the unsigned `.ipa` (artifact `ipa`, also the `latest` release).
- `ios.yml`: build, unit tests, demo screenshots (artifact `shots`), WhisperKit Taglish check. Started by hand: `gh workflow run ios.yml --ref look`.
