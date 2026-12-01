# Files: tidy, find, and watched folders

Three things, all on this Mac:

- **Tidy.** Drop files or a folder on Tarn (the chat window, the Dock icon, or File → Tidy
  Files…). Tarn reads each file and proposes a clear name and a folder, for example
  `Screenshot 2026-11-17 at 16.49.31.png` → `Screenshots/2026-11-17 Rental agreement checklist.png`,
  `INV-2026-1187.pdf` → `Receipts/Invoice Acme Cloud Nov 2026.pdf`. Nothing changes until you
  press Apply, and Undo puts every file back, even after a restart.
- **Find.** "Where's my flight ticket", "the tax PDF from last year". Tarn keeps a small index
  of the folders you choose and answers from it, with the model's help when it's there.
  Chats can use it too (the `find_files` tool).
- **Watched folders.** Settings → Files: the folders to keep searchable, and an optional
  switch to name new screenshots by what's in them.

The Files window (File → Find a File…, ⇧⌘F) has the two parts, Find and Tidy.

## Code

| Part | File |
|---|---|
| Reading a file: kind, dates, document text, words in pictures (Vision), scanned PDFs; the macOS screenshot detector | `Tarn/Services/Files/FileReader.swift` |
| Name rules: sanitising, dates, the fixed folder list, numbering on a clash, parsing the model's reply, the no-model guess | `Tarn/Services/Files/TidyNaming.swift` |
| A tidy plan: which files a drop means, the prompts, proposals, unique destinations | `Tarn/Services/Files/TidyPlanner.swift` |
| Apply and undo, and the log that makes undo survive restarts | `Tarn/Services/Files/TidyJournal.swift` |
| The index (SQLite + FTS5 from the system library) | `Tarn/Services/Files/FileIndex.swift` |
| Plain words → search: keyword reading, the model's reading, the model's pick | `Tarn/Services/Files/FileFinder.swift` |
| FSEvents watcher | `Tarn/Services/Files/FolderWatcher.swift` |
| State and background work behind the window and Settings | `Tarn/Services/Files/FilesController.swift` |
| Debug launch arguments | `Tarn/Services/Files/FilesDebug.swift` |
| Files window, Settings → Files, the rename notice | `Tarn/Views/Files/`, `Tarn/Views/Settings/SettingsView.swift` (`FilesPane`) |
| Chat tool | `Tarn/Services/Tools/FindFilesTool.swift` |
| Tests | `TarnTests/FilesTests.swift` |

Everything Files keeps is in Tarn's data folder, in `files/`: `index.sqlite` (the index),
`tidy-log.json` (every change Tidy or auto-rename made, newest 50 kept), `rename-queue.json`
(screenshots waiting for the model to be loaded).

## Tidy

**What a drop means.** A dropped folder stands for the files directly inside it, not its
subfolders (those are already someone's organisation). A dropped file stands for itself and is
tidied within its own folder. Hidden files, links and app bundles are skipped. At most 500 files.

**Reading.** Pictures: Apple Vision text recognition on a copy scaled to 2,200 px. PDFs: the
text of the first pages (PDFKit); a scan with no text layer has its first page read by text
recognition instead. Word, RTF, OpenDocument: the existing document reader. Text and code: the
start of the file only. Reading runs three files ahead of naming, so the model never waits for it.

**Naming (the fast path).** One short text-only prompt per file: the file's name and up to 600
characters of its text, asking for one line back, `name | folder`. Only a picture with fewer
than four words of text goes to the vision model instead (a 768 px JPEG). Kinds with no text
(video, audio, archives, installers) keep their name and go to their folder.

**Dates.** A date goes first only when the file has one that means something on its own: when a
screenshot (from macOS's name) or a photo (EXIF) was taken: `2026-11-30 Discord profile settings.png`.
A document's date is whatever its text says, and the model puts it in the name itself
(`Invoice Acme Cloud Nov 2026.pdf`).

**Folders.** Only Screenshots, Photos, Receipts, Travel, Documents, Videos, Audio, Archives,
Installers, always inside the folder being tidied. The model may choose Receipts, Travel or
Documents for a document (and Photos for a picture); anything else it says is ignored.

**Names.** No `/ \ : * ? " < > |`, control characters or leading dots; spaces collapsed; at most
80 characters, cut at a word; the original extension kept exactly (it isn't editable in the
plan, so a typo can't make a file unopenable). Names are made unique against the disk and the
other rows, Finder-style: `Invoice Acme 2.pdf`. A row starts ticked only if it changes something.

**Without the model.** With no model installed, or when it fails, names come from the clearest
short line of the file's text (headings and bullets stripped, cut-off words skipped); the plan
says so. Screenshots with nothing readable still get the dated name.

**Apply** renames and moves only. It never deletes and never replaces: a name taken by the time
of Apply gets a number, and the move itself is the kernel's exclusive rename (`renamex_np` with
`RENAME_EXCL`), so a file that appears at the last instant isn't replaced either. Each move is
written to the log the moment it happens, so a crash halfway leaves an exact record.

**Undo** walks the last batch backwards. A file that has moved since is left alone (and counted);
if something new took the original name, the file comes back with a number rather than replace
it. Folders the tidy created are removed only if empty (`rmdir`, which can't remove a file).

## Find

The index has one row per file: path, name, kind, size, created/modified dates, the date taken
(screenshots, photos), and up to 6,000 characters of text (document text, words in pictures).
It is SQLite with FTS5 from the macOS system library (`import SQLite3`; FTS5 is compiled into
the system SQLite, 3.54 on macOS 26, checked by a test). Names are split into words
(`Invoice_Acme-2026.pdf` → "Invoice Acme 2026 pdf", camelCase split too). Building it uses no
model at all.

**At question time:**

1. Keyword results first, instantly: stop words dropped, kind words become kinds ("pdf",
   "screenshot", "photo"…), time words a date range ("last year", "yesterday", "this month",
   a year), plurals lose their "s". Each word matches as a word start, any of them, ranked by
   BM25 with the name counting 10× and the folder 3× the text.
2. With a model installed, the model turns the question into search words with synonyms, kinds
   and a date range ("flight ticket" → flight, ticket, boarding, airline, booking, itinerary, pnr),
   the index returns candidates, and when there is more than one the model picks the best few
   with a line each on why. These replace the keyword results when they arrive.
3. Filters are guesses: if they rule everything out, the date and then the kind are dropped
   rather than say nothing was found. If the model fails or answers nonsense, the keyword
   results stay. A file "belongs" to a time if it was created, changed or taken then.

**The chat tool** `find_files` is offered only when at least one folder is indexed. The chat
model already understands the question, so it passes search words and filters straight to the
index: no second model call.

## Watched folders

Settings → Files → Add Folder… (an open panel). Nothing is read or watched until a folder is
added. Your whole home folder, `~/Library` and system folders are refused; a folder inside a
watched one is already covered; adding a parent replaces the folders inside it.

**Watching** uses FSEvents (file-level events, 1 s latency). Changes are collected until the
folder has been quiet for 3 s, then each changed file is read again, one at a time, on a
background-priority task (efficiency cores, behind anything you are doing), using text
recognition at background priority too. In Low Power Mode the queue pauses (checked every 30 s
while paused). At launch Tarn compares each watched folder with the index by size and
modification time (a stat per file, no reading) to catch changes made while it was closed.
Up to 20,000 files per folder; `node_modules`, `.git`, build folders and the like are skipped.

**Forget this folder** removes its rows and compacts the database. **Rebuild Index** starts over.

## Naming new screenshots

Off by default, per installation (`autoRename`). When on, a file that appears in a watched
folder, was created in the last 10 minutes, and is named the way macOS names screenshots and
screen recordings (`Screenshot 2026-11-30 at 14.23.05.png`, `Screen Shot … PM.png`,
`Screen Recording ….mov`, with an optional `(2)`; or carries macOS's screenshot mark, the
`kMDItemIsScreenCapture` attribute, which also catches other languages) is renamed in place with
the same naming as Tidy. Nothing else is ever renamed automatically.

It never starts the model for this: if the engine isn't loaded and awake, the file waits in
`rename-queue.json` and is named the next time the engine is up (also after a restart), while no
chat is answering. A picture with too little text is named from the image only if the vision
add-on is already loaded; otherwise it gets the dated name or stays as it is.

Each rename goes in the same undo log and shows one quiet notice in the corner of the screen,
"Screenshot renamed", with Undo, for 8 seconds. The notice is a non-activating panel: it doesn't
take the keyboard from the app you're in, and it needs no notification permission.

## Permissions

The only prompt this can cause is macOS's own "Tarn would like to access files in your
Downloads/Desktop/Documents folder", the first time a watched folder there is read, which only
happens after you add that folder. No Full Disk Access, no Accessibility, no notifications.

## Speed and cost (measured 1 Dec 2026, on the owner's Mac, Qwen3.5 9B)

**Tidy, 40 mixed files** (16 screenshots, 5 pictures, 8 PDFs including a scan, 4 Markdown, 2 Word,
1 text, 1 CSV, a zip, a dmg, a screen recording; built by the script in the report):

| | Total | Per file |
|---|---|---|
| With the model, first version of the prompt (JSON reply, 900 chars of text) | 81.3 s | 2.03 s |
| With the model, as shipped (`name \| folder`, 600 chars) | 46.6 s | 1.16 s |
| Without the model | 7.9 s | 0.20 s |

Reading all 40 files took 2.5 s in total (0.02 s for a PDF, 0.05–0.2 s for a screenshot). The
model dominates: about 0.6–1.0 s to process each prompt (~270 tokens per second; this hybrid model
doesn't reuse the instruction from the previous request, so the whole prompt is processed every
time) plus about 0.5 s to write the short answer. Shorter prompts and a one-line answer took 43%
off. The first text recognition after macOS has dropped its language models from memory can
take 15–25 s once; afterwards it is back to 0.05–0.2 s, in any app.

**Find**: keyword results in 0.01–0.1 s; the model's reading and pick 3.9–7 s with the model loaded.

**Index**, two watched folders with 292 files (Swift and Markdown sources, web files, 108
pictures, PDFs): first build 30.4 s on a fresh profile at background priority (65 s in an
earlier run while macOS's text-recognition models were still cold), database 1.5 MB.

**Idle**, after the first index, two watched folders, nothing changing, measured over 90 s twice
(engine not loaded, so only Tarn's own process counts): 0.01 s and 0.36 s of CPU, against 0.01 s
and 0.03 s for the same app with no watched folders; memory footprint 44–46 MB either way. FSEvents
delivered no change batches in any of the runs, and the index queue stayed empty: with nothing
changing, the Files code runs nothing at all (no timers, no polling). The difference in CPU is
within run-to-run noise.

## Limits

- Tidy proposes from the first 600 characters; a document whose first page says little gets a
  vaguer name. The model sometimes adds a date the text doesn't support (seen once in 40:
  "Speculative Decoding Paper Nov 2024"). The plan is there to catch that.
- Pictures with no text are named only if the vision add-on is installed; without it they keep
  their name and go to Photos.
- Find matches words, with the model adding synonyms; it doesn't understand meaning without the
  model (no embeddings). A file whose text is only in an image larger than 60 MB, a locked PDF,
  or a format Tarn can't read is found by its name only.
- The index reads the first 8 pages of a PDF and the first 6,000 characters of anything.
- Dropping on the Dock icon relies on the document types in `project.yml` (rank None, so Tarn
  never becomes a default app). macOS may list Tarn under Open With for some files because of them.
- Auto-rename only knows macOS's own screenshot names and mark; screenshots from other tools
  aren't touched.

## Debug launch arguments (Debug builds only)

All steps log to `tour.log` in the data folder; with `-TarnFilesShots YES` each step asks the
harness for a screenshot (`SHOT <name> <files|settings|notice>`, acknowledged in `tour.ack`, as
`scripts/dev/tour.sh` does). Runs park Tarn's windows off-screen and never bring Tarn to the
front, so they don't get in the way of whoever is using the Mac; `-TarnFilesOnScreen YES` keeps
them on screen for recording a demo. Screenshots by window id (`screencapture -x -l<id>`) work
off-screen too.

| Argument | Does |
|---|---|
| `-TarnFilesWindow find\|tidy` | open the Files window on that part |
| `-TarnAutoRenameOn YES` | switch on naming new screenshots |
| `-TarnIndex /a,/b` | add the folders as searchable, wait for the first index, log files, seconds, database size |
| `-TarnEngineUp YES` | load the model first, log how long it took |
| `-TarnFind "q1\|q2"` | run each search, log the keyword-only and the full results |
| `-TarnChatAsk "question"` | ask in a new chat, log the `find_files` call and the answer |
| `-TarnTidy /folder` | plan a tidy, log every row with read and name times, and the totals |
| `-TarnTidyApply YES` | apply the plan |
| `-TarnTidyUndo YES` | undo the last tidy (works on its own, after a restart) |
| `-TarnNoticePreview YES` | show the rename notice with sample text |
| `-TarnFilesSettings YES` | show Settings → Files (in a stand-in window) |
| `-TarnFilesHold 30` | keep running; logs how many change batches FSEvents delivered meanwhile |
| `-TarnFilesQuit YES` | quit at the end |
