# Memo

A note-taking app for macOS: Markdown that formats as you type, with code, graphs and diagrams that run inside the note.

Notes are ordinary `.md` files in one folder, `Documents/Memos` unless you choose another. Images are in `imgs`, and
Memo's own data (settings, open tabs, earlier versions) is in a hidden `.memo` folder beside them.

## Build and test

    ./build.sh --install   # builds Memo and copies it to /Applications
    ./test.sh              # tests everything; run it after every change
    ./test.sh fast         # only the Markdown and typing rules
    ./test.sh images       # only app tests with "images" in their area or name

Building needs Apple's command line tools; changing `web/` and testing also need Node. The app tests expect Python with
pandas and matplotlib, Java and R too. They run off screen on temporary folders and never touch your notes.

## Features

**Setup.** The first launch asks where to keep notes, how Memo looks, and which writing helps, code languages and Claude
connection you want, then opens a Welcome note. The Help menu brings both back. Settings → Storage moves the notes later,
for example to iCloud Drive; settings and versions go along.

**Writing**

| Type | Get |
| --- | --- |
| `*a*` `**a**` `__a__` `==a==` `~~a~~` | italic, bold, underline, highlight, strikethrough |
| `# ` to `### ` | headings, which collapse |
| `- `, `1. `, `[-] ` | bulleted list, numbered list, checkbox |
| `[Folder/Note]`, `[text](address)` | link to a note or website |
| `[Note#Heading]`, `[#Heading]` | link to a heading, in another note or this one |
| `#tag`, `#math/calculus` | tag, which may have levels |
| `Eigenvalue, $\lambda$:: a number …` | definition: the meaning shows wherever the term is used |
| `$x^2$`, or `$$` on lines of their own | LaTeX equation |
| `\label{energy}` in a `$$` equation, `[#energy]` | number for that equation, reference to it |
| `` `code` ``, or ```` ``` ```` and a language | code |
| `\| a \| b \|`, `> `, `---` | table, quote, divider |

- Highlights are yellow, or another color with a dot in front: `==🟢green==`. Choose it from the list that appears after typing
  `==`, or beside the highlighter button, which then keeps that color. The dot only shows while the cursor is there.
- Settings has switches for closing brackets, spellcheck, text replacements (`-->` becomes →; you can add your own) and
  turning typed math into equations (`3^5`; off at first). None of them change code.
- Links follow notes that are renamed or moved. Links to a heading don't follow when the heading is reworded; they still
  open the note.
- The bar at the bottom shows how many notes link to this one, and lists them with the lines the links are in.
- Click a tag to find every note with it, or choose one in the search's filters. `#math` also finds `#math/calculus`. In the
  search box, tags and words can be combined.
- Pasted images are copied to `imgs` and dragged ones moved there, named after the note: `bio_week_1_img1.png`.
- Settings → Appearance has the font, text size, line spacing and page width.
- The line above the notes in the sidebar says how they are sorted: by name, last modified or date created. Click it to
  change that. Folders come first.
- Notes export to PDF from the File menu, or by right-clicking the note or its tab. Memo then asks where it goes: Save to
  Files opens the Mac's save dialog, with the note's title as the name, and Share opens the Mac's share menu (AirDrop, Mail,
  Messages and other apps that take part in it). Settings → PDF has the folder where saving starts, text size and margins,
  and whether the dates show.

**Definitions.** `::` with a space after it gives a word, phrase, symbol or equation its meaning; `std::vector` stays text.
Rest the pointer on the term in any note to see it, and click the note's name to go there.

- Commas separate names for one thing. What is indented below, and an equation, graph, table, code or image right below,
  belongs to the meaning.
- ⇧⌘D shows what the term at the cursor means, or starts a definition if it has none.
- Plurals and capitals don't matter, except in abbreviations (SET isn't set). The longest term wins. Nothing in code or links
  counts. A single letter is a symbol, which only equations use.
- With several definitions, the nearest is shown: this note's, its folder's, the rest of the course (top folder), then the
  others, the oldest first. Symbols only have meanings from their own course.
- The first use under each heading has a dotted underline.
- Settings → Editor can turn definitions off, which makes `::` ordinary text.

**Numbered equations.** An equation on lines of its own has a number once it has a `\label`. `[#name]` shows that number, which
follows when equations are added, moved or removed. Rest the pointer on it to see the equation; click it to go there.

- After `[#`, Memo lists the note's headings and equations. Choosing an equation without a label gives it one.
- `[Note#name]` goes to an equation in another note, but shows its name, not its number.
- The rows of `align`, `gather` and the like all have numbers, except with `\notag`. `\tag{A}` sets one by hand.
- Changing a label doesn't change the references to it.

**Outline and definitions.**

- The sidebar has two sections, Notes and Outline, one above the other. The outline lists the open note's headings and
  marks the one you are at; click one to go there. Equations in headings show as plain text. Click a section's title to
  fold or unfold it, and drag the line between them to share the space. ⌥⌘O folds or unfolds the outline.
- When the open notes don't fit across the window, the tabs you aren't in get smaller, and past that the row scrolls.
- The book at the right end of the bar (⌥⌘L) opens a panel with the terms this note uses or defines and their meanings,
  from A to Z or in the order of the note, or those of all notes, by course. It can be searched, its edge dragged, and +
  defines the word at the cursor.

**PDFs beside notes.** Drag a PDF (slides, a reading, a problem set) onto a note: it is copied to its subject's `docs` folder,
such as `Math/docs`, and opens beside it. Headings that are also in the PDF get a small icon. Rest the pointer on it to see the page, and click it to go
there. Memo finds these by itself, and again when the note or the PDF changes; nothing is written in the note.

- When Memo has the wrong page or none, go to the right one in the PDF, or click it, and choose “Link to p. 5 instead” on the
  icon's card. A heading without an icon shows one to click when the pointer is on it. Or right-click a page → Link This Page
  to. These links stay with their heading when the note or the PDF changes, and the card can go back to what Memo finds.
- Pencils at the left of the PDF's pages go the other way, to the heading in the note. Right-click one to change or remove its link.
- A PDF only links to notes in its own folder and the folders inside it, so courses don't mix. `docs` counts as the folder it
  is in: PDFs in `Math/docs` link to all notes in `Math`.
- New PDFs go to the nearest `docs` folder in or around the note's folder. If there is none, Memo makes one in the subject:
  folders such as Week 3, Lectures or Homework count as parts of the folder they are in.
- PDFs put beside notes in Finder are moved to `docs` too, a moment after they arrive, and Memo offers to undo that. PDFs that
  were there before, or that you move out of `docs`, stay; right-click their folder to move them. Folders without notes are
  left as they are.
- In one folder, numbers in names decide what belongs together: notes called Lecture 24 never link to slides called lec31,
  unless you drag those onto the note.
- Memo compares the headings first, then the text under them and the order. When it isn't sure, there is no icon. The × in
  the card removes a wrong link for good.
- Problem 3, Figure 2.1 and the like are found by number, in PDFs that are surely the note's: same number in the name, or
  dragged onto it. Problems written like 22-7 are found in any PDF of the folder once a note has two of them.
- Scans and handwriting are read with the Mac's own text recognition. Nothing leaves the Mac. The first time can take half
  a minute.
- PDFs are in the sidebar, where they can also be dropped, and in the search by name. ⌥⌘P shows or hides the one beside the
  note, which stays where you left it; ⇧⌘P adds one. It takes the place of the definitions.

**Version history.** Memo saves versions as you edit, shows what changed, and restores any of them. Settings → Storage sets
how often and how many. Past the limit, versions close together go first; ones you saved yourself stay. Versions hold text
only and are in the notes folder, so they are no backup.

**Code blocks.** Python, Java, C++, JavaScript (Node), R, HTML and CSS. Code, terminal, graph and diagram blocks are in
the bar's block menu. In a note with code, the menu at the bottom of the window runs all of it or restarts the session. Each note has one session per language, so variables
carry from block to block (in C++, only includes, types and functions). Results last while the note is open; a PDF keeps
them. Code runs with your full permissions, so only run code you trust. Settings → Code sets line numbers, text size, whether long
lines wrap or scroll, the language of new blocks, and when a
session left alone ends: after 30 minutes, later, or only when the note closes.

**Terminal blocks.** `terminal` runs zsh in the note's folder. Packages from pip, npm and `install.packages` go to
`~/Library/Memo/packages`, apart from the rest of the Mac. Changing Homebrew, Anaconda or apps is blocked unless
Settings → Code allows it, which guards against accidents, not malicious code. `sudo` and full-window programs don't work.

**Graphs.** `graph` draws in 2D or 3D: curves (`y = x^2`), equations (`x^2 + y^2 = 9`), areas (`y > x`), points, parametric
and polar curves, surfaces (`z = x y`), sliders (`a = 1 [0, 5]`) and conditions (`y = x {0 < x < 3}`). Lines are typed as
math and saved as plain text.

**Diagrams.** `diagram` has boxes and connections you drag into place, saved as text that can also be typed:

    start: Open the app @ 40,40 {round, green}
    start -> home: first time {dashed}

Other apps see graphs and diagrams as text, so Memo keeps a picture of each in `imgs`, linked under the block. Settings →
Storage turns this off.

**Claude (optional).** Settings → Claude lets the Claude Mac app find, search and read your notes, never change them. The
website and phone app can't reach them.

- Double-click a folder there to make it Secret. Claude can't see it or anything in it, even after it is renamed or moved.
- Settings shows when Claude last read notes, and has a switch that stops it.
- Right-click a folder in the sidebar to copy instructions that make a Claude project always check it.

## Code

- `Sources/Memo`: the app (AppKit and SwiftUI), with its tests in `Tests`.
- `Sources/Memo/Documents`: PDFs. `DocumentText` reads them, `DocumentMatcher` finds a note's headings in them, `Documents`
  decides which belong to a note, `Filing` moves new ones to docs folders, `DocumentView` is the viewer, and `HeadingMarks` has its pencils. `LostSpaces` finds
  the spaces between words that macOS misses in some PDFs, many made with LaTeX among them, and `Words` sees through typing
  errors, abbreviations and lost or extra spaces in notes and PDFs, with the Mac's spelling checker to tell which words are real. `web/src/documents.js` draws the icons.
- `Sources/MemoConnector`: the MCP server that the Claude app starts. `Sources/MemoShared` is what it shares with Memo.
- `web/src`: the editor page (CodeMirror, KaTeX, MathLive), bundled into `Resources/web`. Its tests are in `web/test`.
- `Resources/kernels`: the programs that run code blocks; `PROTOCOL.md` explains how Memo talks to them.
- `findNote` and `findPlace` in `web/src/links.js` and `NoteIndex` in `Links.swift` must agree on what a link means, and
  `headingsOf` and `readTag` in `web/src`, `NoteScan` in `NoteLinks.swift` and `NoteSection` on what a heading and a tag are.
- `web/src/terms.js` reads definitions and finds where terms are used; `card.js` shows them. `NoteScan` only collects the
  lines that may define something.
- `web/src/equations.js` numbers equations and finds their labels, which `NoteScan` collects too. `panel.js` is the panel.