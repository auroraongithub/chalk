# chalk v1 spec

The lecture is the meat. Slides and handouts are supplementary: they fix spellings, fill small gaps and add a little, never the bulk. Notes stay within what the professor actually taught, worded the way they explained it, not in the materials' jargon.

## Structure
School year > Subject > Term > Class.
- **School year**: e.g. "2026–2027". The current one is expanded on Home and older ones collapsed. Subjects and classes can be moved to another year later.
- **Subject**: e.g. "CS 101". Has a word list (see below).
- **Term**: named freely by the user (Prelim, Midterm, Finals, "Unit 2", ...), created inside a subject. A new recording goes into the subject's latest term by default; it can be changed when starting or afterwards.
- **Class**: one recording, auto-named by date ("Dec 16"), renamable.
- Select several classes and move them to another term, subject or year.

## Screens (iPhone, SwiftUI, Liquid Glass)
**Home**: one scrolling list grouped school year > subject > term > classes. Settings button top right. Glass **+** button bottom right starts a recording. Search across all transcripts and notes from the top. Long-press or Select mode to move items.

**Start**: tapping + asks for the subject (recent ones first, or a new one) and the term (defaults to the latest). Then Start. Always picked by hand.

**Live** (during class):
- Big transcript that fills the screen and animates: words fade in, lines slide into place, corrections animate.
- Glass bar with timer, input level, **Mark** and **End**.
- **Mark** drops a flag at that moment; the notes give the surrounding minute extra weight, and it shows as a highlight in the transcript.
- Camera button: photos of the board or slides, pinned to that moment.
- **Live Activity** on the Lock Screen and Dynamic Island: subject, timer, the latest line, and a Mark button.
- Silence handling: after ~5 min of near silence, a notification asks "Class over?" with Stop. After 15 min of silence it stops itself and trims the silent tail.

**Class page** (after End):
- Notes / Transcript switcher at the top. Tapping a note jumps to where it was said.
- Glass audio scrubber at the bottom. Tapping a line plays the audio from there.
- **Ask about this class**: a chat answered from the transcript ("what did she say about foreign keys?").
- Editing: ask for changes in words, edit the Markdown directly, regenerate.
- Fix the transcript: correcting a misheard word adds it to the subject's word list.
- Manually mark parts of the transcript or notes as important.
- Add material any time (photos, PDF/PPT). This makes a small, supplementary update to the notes and keeps the user's edits; it never dumps the material in.

**Subject page**: terms with their classes, the word list, and **Study**: a reviewer built from all of a term's or the whole subject's lectures ("reviewer for the midterm").

**Settings**: server (nijika URL plus a pairing/token entry), connectors (toybox on by default), Whisper model download, storage (delete old audio), About. Tapping the version 7 times turns on **dev mode**.

**Dev mode** (adds a Developer section in Settings and an optional stats overlay on Live):
- Model and settings switcher: Whisper model, piece length, silence threshold, language hint. Re-run an old recording with different settings to compare.
- Logs and server tools: app log, server/sync status, upload queue, force resend, export a class's raw files, the notes prompt that was used.

## Notes format and editor
- Notes are a block document, Notion-style. Blocks: text, heading 1-4, toggle heading 1-4, bulleted, numbered, to-do, toggle list, quote, callout, code, block equation, divider, 2-5 columns, image (photos/slides). Inline: bold, italic, underline, strikethrough, code, link, inline equation, text and background colours.
- Stored as Notion-flavored Markdown (`<details>`/toggle headings `{toggle="true"}`, `<callout>`, `<columns>`, `{color="..."}`), so notes port to Notion as they are and stay plain text everywhere else.
- Digestible by default: the visible layer is short (summary, topic headings with the few points that matter, exam callouts). Explanations, examples, side remarks and the professor's exact quotes sit folded inside toggles. Nothing from the lecture is cut, only folded.
- The editor (native SwiftUI) works like Notion's: type `/` for the block menu, a format bar for the selection, turn a block into another type, indent/outdent to nest, drag to reorder, tap a toggle to fold/unfold, fold/unfold all. Same editor for the transcript (fix words) and the Study reviewer.

## Notes
- Made automatically after End, once the transcript is complete and the phone has internet (queued if offline). A notification says when they're ready.
- Written in English, with the professor's notable Taglish wording kept in quotes where it carries meaning.
- Content: what was taught, as an outline; definitions in the professor's terms; worked examples; what was stressed or hinted for exams (Marks plus auto-detected moments where the surrounding talk is real content); announcements and deadlines; `q :: a` flashcards; unclear bits with timestamps.
- Connectors (toybox, Obsidian folder, Notion) come after the app itself is done.

## Recording and transcription
- One continuous recording kept on the phone, compressed audio, and kept after the notes are made (deletable in Settings).
- Pieces of ~30 s cut at quiet moments, transcribed on the phone with WhisperKit (multilingual turbo-class model, Neural Engine). Text pieces go to the server as they're made.
- **Subject word list**: names and jargon fed to Whisper as a prompt so it spells them right. It grows from transcript fixes.

## Later
Android (own Compose UI), Notion/Obsidian connectors, word-by-word streaming, Moodle slides pulled automatically, selling (store version uses the API instead of the personal plan).
