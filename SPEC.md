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
Two tabs at the bottom: **Classes** and **Review**. A recording bar shows on every page while a class is recording; tapping it opens Live. Search (top left) looks through every transcript and note.

**Classes (Home)**: school year > subject > term > classes, terms fold. Glass **+** starts a recording. Settings top right. Move a class from its row or page (another term, subject or year).

**Start (+)**: picks the class that's on now from the timetable (shown on top), else the subject list with "Next class: …" under it; the term defaults to the latest. **Add Schedule** shows when the picked subject has none. A schedule is never required.

**Live** (during class):
- Big transcript that fills the screen and animates: words fade in, lines slide into place, corrections animate. Live time in the transcript.
- Glass bar with timer, input level, **Mark** and **End**. Camera button: photos of the board or slides, pinned to that moment (kept in the class's Materials).
- **Mark** drops a flag at that moment; the notes give the surrounding minute extra weight.
- **Live Activity** on the Lock Screen: subject, timer, the latest line, and a Mark button.
- Silence handling: after a long quiet stretch, a notification asks "Class over?" with Stop.

**Class page**: three tabs at the top, as icons: Notes, Transcript, Materials.
- Notes: the block editor; timestamps seek the audio. Flashcards render as a card deck.
- Transcript: tap a line to play from there; edit or delete lines (fixes add to the word list). **Speakers**: after class the recording goes to the notes computer over Wi-Fi, which groups the lines by voice; the voice that talks most is the professor, other lines are grey and labeled Student. A line's menu fixes a wrong label. Off in Settings.
- Materials: **My Notes** (the student's own notes, same editor, kept apart; **Merge** sends a copy into chalk's notes) and everything added (photos, files, text) with the originals kept on the phone. Adding material updates the notes a little; it never dumps it in.
- Bottom bar: play, waveform scrubber, **Continue Recording** (confirmed), and **Recap** (headphones). Recap: the first time, pick Conversation (two voices) or Explainer (one voice); the script is written on the notes server and read by the iPhone's voices (cloud voices later). While a recap plays the bar switches to it (play/pause, progress, speed and the ⋯ menu); the headphones switch back. Lock screen controls work.
- Top right: **Ask** (chats about this class; several chats, rename, delete) and ⋯ (Quiz Me, Brain Dump, Change Notes, Write Notes Again, Add Material, Share, Rename, Move, Delete).
- **Ask > Teach It Back**: a classmate who missed class asks you to teach it and keeps asking while your explanation is vague, incomplete or wrong. **End** shows what you explained well and what's still unclear, with a flashcard for each gap.

**Quiz**: from the class page, a Review row's menu, or the subject's Study page. 5, 10 or 20 questions, an optional focus; multiple choice, true or false, and short answers (graded on meaning, Taglish answers are fine). Each answer shows why, and where in which class it was said. Results list what was missed.

**Brain Dump**: write (or dictate) everything you remember without looking, about one class, a term, a subject, or one topic (the notes' headings). Check sorts the important points into Missed, Vague and Remembered, and adds a card for each gap. Offered right after a class ends and as a reminder three hours later; both can be turned off in Settings. Drafts are kept.

**Review tab**: every flashcard (`q :: a` in the notes), by school year > subject > term > class. Practice what's due, or everything in a set; pause a card or a whole group; edit or delete cards; spaced repetition with a daily limit for new cards. Each row's menu: Practice Due, Practice All, Show Cards, Quiz Me, Brain Dump, Pause.

**Subject page**: terms with their classes, **Study** (ask across the subject's classes, Quiz Me, Brain Dump, study guides from picked classes), the **Schedule** (days and times per weekday, optional "remind me to record" notifications that open the + sheet), and the word list.

**Settings**: notes computer (link by QR), transcription (online first: Groq, then Cloudflare; the on-iPhone model as the fallback), appearance (Automatic/Light/Dark), Brain Dump (after class, reminder), storage, onboarding again. Tapping the version 7 times turns on **Developer** (model, piece and silence settings, queue, log, sample classes).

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
- Online first: each piece goes straight from the phone to Groq whisper-large-v3-turbo, then Cloudflare Workers AI when Groq's free limit is hit, then WhisperKit on the phone. Pieces are sent in parallel.
- **Subject word list**: names and jargon; it grows from transcript fixes and fixes spellings. (Sending it to WhisperKit as a prompt blanked Taglish output, so that's off by default.)

## Later
Remembering the professor's voice across classes, import a recording, accounts and backup, free plan and paywall, sharing, export connectors, Soniox for word-by-word streaming, Android (own Compose UI), Notion/Obsidian connectors, word-by-word streaming, Moodle slides pulled automatically, selling (store version uses the API instead of the personal plan).
