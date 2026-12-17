# Next features: screens and states (draft, Dec 17)

Decisions from Sean are marked ✔. Build order is easiest first (see the end).

## 1. Timetable
✔ Optional schedule per subject, set in the + sheet (when making a subject) and on the subject page. ✔ A time per day.

**Subject page → Schedule row** ("Mon, Wed 9:30" or "None"). Opens the Schedule screen:
- Day buttons M–S (filled = on). Each day that's on gets its own Starts / Ends rows.
- "Remind me to record" toggle (a notification at the start time, only on class days).
- Clear Schedule (red, at the bottom) when one exists.

**+ sheet**
- Empty (no schedules anywhere): as today, last used subject picked.
- A class is on now (or starts within 15 min / ended under 15 min ago): that subject is at the top under "Now", picked, with its days and times under the name.
- No class now: "Next: Physics 2 · 1:00 PM" line under the list, last used subject picked.
- New subject form: an "Add Schedule" row under the name (optional).

**Notification**: "IT 212 starts now. Tap to record." Tapping opens the + sheet with that subject picked (never starts recording by itself).

## 2. Quiz
✔ Multiple choice, short answer, true or false. ✔ Started from a Review row's long-press menu and a class's ⋯ menu. Length 5, 10 or 20.

**Start sheet**: scope title, length picker (5 / 10 / 20), "Start Quiz". Below: last score for this scope, if any.
**Making it**: "Making your quiz…" with a progress line (questions come from the notes and the transcript; made on the notes server). Offline: "Needs the notes server. Try again when you're online."
**Question**, one of:
- Multiple choice: 4 options. Tap one → right answer green with a check, a wrong pick red. Explanation under it, and "Hear it · 31:05" to play that moment.
- True or false: two big buttons, same feedback.
- Short answer: a text field and a mic. "Check" grades it: Right / Partly / Wrong, with what was missing.
- Bottom: "Next" (after answering). Top: ×, scope, "3 of 10", a thin progress line.
**Leaving midway**: "End quiz?" End / Keep Going. Progress isn't kept.
**Results**: "8 of 10", then Missed (question, right answer, class and time, tap to hear). "Quiz Again" (new questions) and "Done". Missed questions become flashcards in Review (shown as a footnote).

## 3. Brain Dump
✔ Offered right after class ends (on/off in Settings), a notification that evening and after 1 day and 1 week (on/off), and any time from the class's ⋯ menu and Review's row menu.

**Prompt** (after ending a class, once notes are ready): a sheet "Brain Dump now?" Start / Later. Later = the evening notification.
**Writing**: title "Everything you remember from this class", notes hidden. Type or tap the mic (Taglish fine). A running timer, no limit. "Check Against Class" (disabled while empty).
**Checking**: "Checking…" (server compares with the transcript and key points).
**Results**: "You remembered 6 of 10", a bar, then Missed (red), Partly (amber), Got it (green); each point with its time to hear. "Add N Flashcards" makes cards from missed and partly points. Done.
**Again later**: the class shows "Last Brain Dump: 6 of 10 · Dec 15" in its ⋯ menu entry; the next result shows the change ("8 of 10, up 2").

## 4. Teach It Back
✔ A mode in Ask. ✔ Talk or type.

**Ask start screen**: under "Ask anything about this class", a second button "Teach It Back".
**Session**: chalk opens with "Teach me today's class. Start anywhere." You answer (mic or keyboard). chalk plays a curious classmate: when your explanation is vague, incomplete or wrong, it asks follow-ups until it's clear, using the recording to know what's missing. It never lectures you.
**End**: "I've got it" (you) or chalk says it understands → a summary card: Explained well / Still unclear (with times to hear) / "Add Flashcards" for the unclear parts. Sessions are saved like other Ask chats, titled "Teach It Back · Dec 15".

## 5. Recap (listen)
✔ Pick per recap: two hosts talking, or one narrator. ✔ iPhone's built-in voices now, natural cloud voices later.

**Notes top**: a "Listen" row with a play button. First time: a choice "Conversation" / "Explainer", then "Making your recap…".
**Script**: written by the notes server from the notes and transcript: explains in plain words, goes deeper where the professor did, uses examples; length fits the class (about 3–12 min). Conversation = two voices asking and answering.
**Player**: play/pause, 15 s back, speed (1×, 1.25×, 1.5×), time left; keeps playing with the screen locked (lock screen controls). "Make Again" in its menu (switch style).
**Offline**: a recap already made plays offline; making one needs the server.

## 6. My Notes and Materials
✔ My notes stay as written; the study notes get a merged copy.

**Live screen**: a "Write" button opens My Notes as a sheet over the live transcript (half height, drag to full). Same editor as study notes (headings, lists, toggles, callouts, equations, slash menu, images). Keyboard bar: Camera, Photos, File; whatever's added goes in at the cursor with the recording time and into Materials.
**Live camera button** (not writing): the photo goes to Materials with its time (as today, plus it's kept).
**After class**: notes are written with My Notes in mind:
- Points from your notes get a grey line on the left.
- "Not in your notes" box at the top (red line), each with its time. Only shown when you wrote notes.
**Materials tab** (third icon in the class switcher): My Notes (opens your notes, editable), Photos (grid with times, tap = full screen, swipe; long-press Delete), Files (name, pages; tap = preview). "Add" (Camera, Photos, File). Empty: "Photos, files and your own notes from this class show up here."
**Deleting a material**: asks "Also update the notes?" Update / Keep Notes.

## 7. Speakers
✔ Students shown, labeled and greyed.

**Transcript**: each line labeled Professor or Student (students greyed). A run of lines by one person gets one label. Long-press a label: "This is the professor" / "This is a student" / Rename.
**⋯ menu**: Show Students (on), Rename Speakers….
**Notes**: use what the professor said; student questions only when the professor answers them.
**Unsure**: lines with no confident speaker show no label.

## Build order (easiest first)
1. Timetable (app only).
2. Quiz.
3. Teach It Back (a mode on the existing Ask).
4. Brain Dump.
5. Recap with built-in voices.
6. My Notes and Materials.
7. Speakers (needs speaker detection in transcription; hardest).
