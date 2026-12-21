# Memo

A note-taking app for macOS: Markdown notes that format as you type, with code blocks that run inside the note.
Everything is kept in one folder, `Documents/Memos` unless you choose another. Notes are ordinary `.md` files, images are
in `imgs`, and Memo's own data (settings, folder colors, open tabs, earlier versions of notes) is in the hidden folder `.memo`.

## First launch

The first time Memo opens, a short setup asks where to keep notes (this Mac, iCloud Drive, or another folder), how Memo
should look, which writing helps to turn on, and shows which code languages this Mac can run, with where to get the
others. It then opens a Welcome note to try things in. Help → Set Up Memo shows the setup again, and Help → Welcome Note
brings the note back.

Settings → Storage moves the notes to another folder later. A folder without notes gets everything moved into it,
settings and versions included; a folder that already has notes (for example one another Mac keeps in iCloud Drive) is
used as it is, and the old notes stay where they were. The settings live in the folder, so they travel with the notes.

Other apps and devices see graphs and diagrams as text, so Memo also keeps a picture of each one in `imgs`, linked on the
line under the block (`![Graph](imgs/bio_week_1_graph1.png)`). Memo hides that line, draws the picture again when the block
changes, and deletes it with the block. Settings → Storage → Pictures of graphs and diagrams turns this off.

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

- `web/test`: the Markdown dialect, links, what Return, Tab and Delete do, text replacement, pictures of graphs and diagrams, the PDF's HTML, and comparing versions.
- `Sources/Memo/Tests`: everything else, by area: Organization, Dates, Writing, Saving, Code, Images, Export, Settings,
  Layout, Search, Safety, Terminal, Graph, Diagram, History, Pictures and Setup. They are compiled only into the copy `test.sh` builds, never into Memo itself.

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

Some combinations turn into one symbol when you type a space, Return or something else after them: `-->` →, `==>` ⇒, `<=` ≤,
`!=` ≠, `--` —, `...` …, `(c)` © and others. Settings → Replacements lists them all, each with its own checkbox, takes your
own, and can use the ones from System Settings → Keyboard too. Fractions (`1/2` ½) are off at first, as 3/4 may be a date. It
never happens in code, equations or links, or after a `\`, and ⌘Z right after it brings back what you typed.

A bracketed link is found beside the current note first, then from the top of Memos, then anywhere if only one note has
that name. Links are updated when notes are moved or renamed. Brackets that lead nowhere stay plain text.

Images you paste are copied to `imgs`; ones you drag in are moved there. They are named after the note's folders and title,
so the first one in `Bio/Week 1` is `bio_week_1_img1.png`. Images keep their names when notes are moved or renamed, and a
new image never takes a number that a file or a link still uses.

## Version history

While you edit a note, Memo saves a version of it every 10 minutes, and one when the note closes. ⌘Y shows them with what
changed: green is only in the version you look at, red only in the one it is compared with. Restore makes a version the note's
text again, after saving what the note says now. ⌥⌘S saves a version yourself, with a name if you like.

Settings → Storage sets how often versions are saved and how many are kept (100 for each note at first). Past that, Memo
deletes versions that are close together for their age, so the history still reaches back to the first one. Versions you saved
or named stay until you delete them. Versions hold the text only, not pictures or results, and are no backup: they are in the
same folder as the notes. Those of a deleted note are kept for a month.

## Code blocks

Python, Java, C++, JavaScript, R, HTML and CSS. Each note has its own session per language: imports and variables carry
from block to block until the note is closed, the session is restarted, or nothing happens in the note for 30 minutes.
Results are kept only while the note is open; export a PDF to keep them. In a PDF, photos are shrunk to what a page can show; the
files in `imgs` stay as they are.

- **C++** is compiled, so `#include`s, types and functions carry over but the values of variables don't.
- **JavaScript** runs in Node. Packages are found in the note's folder, or where terminal blocks install them.
- **HTML** shows as a page in the note. Run a **CSS** block to style the note's HTML blocks.
- Code runs with your full permissions, like a script in Terminal. Only run code you trust.

### Terminal

A `terminal` block runs commands in one zsh session per note, starting in the note's folder. `cd`, variables and functions
carry from block to block. If a command asks something, a box to answer in appears. Programs that need a whole window, such
as `vim` and `top`, don't work in a note, and neither does `sudo`. Blocks marked `bash` or `sh` are only shown, never run.

What you install goes to `~/Library/Memo/packages`, shared by all notes and apart from the rest of the Mac. Delete that
folder to start over.

- **pip** installs into an environment based on the Mac's own Python, whose packages can still be used. Python blocks run in it.
- **npm install** works anywhere; JavaScript blocks find the package. In a folder with a `package.json`, npm works as usual.
- **install.packages** in R blocks installs there too.

Terminal blocks can't write to Homebrew, Anaconda, `/Applications`, `/Library` or the shell's settings, so `brew install`
is refused. Settings → Code → Let terminal blocks change this Mac allows it. This guards against accidents, not against
programs that mean harm: a terminal block can still change or delete your own files.

## Graphs

A `graph` block is a list of expressions beside their graph. 2D or 3D is chosen with a switch.

| Type | Get |
| --- | --- |
| `y = x^2`, `x = y^2`, `f(x) = sin x` | curves; `f(2)` and `f'(x)` work in other lines |
| `x^2 + y^2 = 9` | any equation in x and y; with z, a surface |
| `y > x`, `0 < x < 5` | areas |
| `a = 1 [0, 5]` | a value with a slider |
| `(2, 3)`, `(cos t, sin t)`, `r = 1 + cos(θ)` | points, curves along t, polar curves |
| `z = x y`, `(cos t, sin t, t/5)`, `(u, v, u v)` | surfaces and curves in space |
| `y = x {0 < x < 3}` | only where a condition holds |

Lines are typed as math, as in Desmos: `/` starts a fraction, `^` a power, `sqrt` a root, `sin`, `ln` and the rest become
functions, `pi` and `theta` become π and θ, and brackets close themselves (unless Settings → Writing turns closing
brackets off). → steps out of a fraction or a power, ↑ and ↓ go between lines, and a line that starts with `"` is a note.
The note itself keeps each line as plain text, like `y = (x + 1)/2`, so it reads the same in other apps.

Drag to move or turn it, pinch or ⌘-scroll to zoom, and point at a curve to read its values. Click a line's dot for its
color or to hide it.

## Diagrams

In a `diagram` block, double-click an empty place to add a box, drag the dot on a box's side to another box to connect them,
and double-click a box or a line to write on it. Shift-click or Shift-drag selects several; ⌘D duplicates, Delete deletes.

It is saved as text that can also be typed. Boxes without a place are arranged by themselves:

    start: Open the app @ 40,40 {round, green}
    start -> home: first time {dashed}

Graphs and diagrams change the note as you work on them, so ⌘Z undoes it. They are pictures in the PDF.

## How it is put together

- `Sources/Memo`: the app (AppKit and SwiftUI). `Library` is the folder of notes, `Workspace` the window's state,
  `EditorController` one open note, `History` the earlier versions of notes, `CodeSession` its running code, `CppProgram` how C++ blocks build on each other,
  `Packages` where terminal blocks install things.
- `web/src`: the editor page, built on CodeMirror and KaTeX. `syntax.js` is the Markdown dialect, `preview.js` the live
  formatting, `render.js` the PDF version, `compare.js` what changed between two versions, `embed.js` what graphs and diagrams share, `graph-tex.js` how graph lines turn into math and back. Graph lines are typed
  in MathLive fields (`mathfield.js`), bundled apart into `mathlive.js` and loaded only by notes with a graph. `npm run build` bundles it into `Resources/web`.
- `Resources/kernels`: the program behind each language's session; `PROTOCOL.md` there explains how Memo talks to them.
- `findNote` in `web/src/links.js` and `NoteIndex` in `Links.swift` must agree on what a link means.
