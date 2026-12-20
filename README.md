# Memo

A note-taking app for macOS: Markdown notes that format as you type, with code blocks that run inside the note.
Everything is kept in `Documents/Memos`. Notes are ordinary `.md` files, images are in `imgs`, and Memo's own data
(settings, folder colors, open tabs) is in the hidden folder `.memo`.

## Build

    ./build.sh             # makes build/Memo.app
    ./build.sh --install   # also copies it to /Applications and opens it

Needs Apple's command line tools. Node is needed only to change the editor page (`web/`) and to run the tests.

## Test

Run this after every change:

    ./test.sh              # everything, about a minute and a half
    ./test.sh fast         # only the Markdown and typing rules, about a second
    ./test.sh images       # only the app tests whose area or name contains "images"

The app tests run the real app on temporary folders, off screen. They don't touch `Documents/Memos`, the Trash, Downloads
or the browser, and don't take the keyboard. They expect Python with pandas and matplotlib, Java, Node, R and Apple's
command line tools to be installed. A failure names what should have been true and keeps that test's files.

- `web/test`: the Markdown dialect, links, what Return, Tab and Delete do, and the PDF's HTML.
- `Sources/Memo/Tests`: everything else, by area: Organization, Dates, Writing, Saving, Code, Images, Export, Settings,
  Layout, Search and Safety. They are compiled only into the copy `test.sh` builds, never into Memo itself.

When something breaks that no test noticed, add a test for it before fixing it.

## Writing

| Type | Get |
| --- | --- |
| `*a*` `**a**` `__a__` `==a==` `~~a~~` | italic, bold, underline, highlight, strikethrough |
| `# ` `## ` `### ` | headings; click the arrow beside one to collapse what is under it |
| `- ` or `* ` | bulleted list |
| `1. ` `1) ` `(1) ` `[1] ` | numbered list |
| `[-] ` (done: `[x] `) | checkbox; click to tick |
| `[Folder/Note]`, `[example.com]`, `[text](address)` | link to a note or website |
| `$x^2$`, or `$$` on lines of their own | equations (LaTeX) |
| `` `code` ``, or ```` ```python ```` … ```` ``` ```` | code |
| `\| a \| b \|` then `\| --- \| --- \|` | table; click a cell to edit it, Tab to move |
| `> ` and `---` | quote, divider |

Brackets and quotes close as you type them, and misspelled words are underlined; both can be turned off in Settings →
Editor. While you edit an equation it is monospace, with mistakes in red. ⌥⌘[ collapses or expands the section the cursor
is in and ⌥⌘] all of them. Collapsing only changes how the open note looks, not its file or its PDF.

With “Turn typed math into equations” on (Settings → Editor; off at first), `3^5` becomes `$3^5$` and `10^12` becomes
`$10^{12}$` when you type a space or Return after it. It takes a number and a sign of math: `^`, `+`, `*`, `=`, `<`, `>`, a
subscript, or a function such as `sqrt(16)`. So `I/O`, `1/2`, `24/7`, `12/19`, `3-5` and `C++` stay as they are, and so do
code, links, and everything you wrote before. ⌘Z right after it brings back what you typed and keeps it that way.

A bracketed link is found beside the current note first, then from the top of Memos, then anywhere if only one note has
that name. Links are updated when notes are moved or renamed. Brackets that lead nowhere stay plain text.

Images you paste are copied to `imgs`; ones you drag in are moved there. They are named after the note's folders and title,
so the first one in `Bio/Week 1` is `bio_week_1_img1.png`. Images keep their names when notes are moved or renamed, and a
new image never takes a number that a file or a link still uses.

## Code blocks

Python, Java, C++, JavaScript, R, HTML and CSS. Each note has its own session per language: imports and variables carry
from block to block until the note is closed, the session is restarted, or nothing happens in the note for 30 minutes.
Results are kept only while the note is open; export a PDF to keep them.

- **C++** is compiled, so `#include`s, types and functions carry over but the values of variables don't.
- **JavaScript** runs in Node. Packages are found in the note's folder or installed globally.
- **HTML** shows as a page in the note. Run a **CSS** block to style the note's HTML blocks.
- Code runs with your full permissions, like a script in Terminal. Only run code you trust.

## How it is put together

- `Sources/Memo`: the app (AppKit and SwiftUI). `Library` is the folder of notes, `Workspace` the window's state,
  `EditorController` one open note, `CodeSession` its running code, `CppProgram` how C++ blocks build on each other.
- `web/src`: the editor page, built on CodeMirror and KaTeX. `syntax.js` is the Markdown dialect, `preview.js` the live
  formatting, `render.js` the PDF version. `npm run build` bundles it into `Resources/web`.
- `Resources/kernels`: the program behind each language's session; `PROTOCOL.md` there explains how Memo talks to them.
- `findNote` in `web/src/links.js` and `NoteIndex` in `Links.swift` must agree on what a link means.
