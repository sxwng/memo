# Memo

A native macOS app for class notes. Write in Markdown that formats as you type, keep the lecture's slides beside your notes,
and run code, graphs and diagrams inside them.

## What makes it useful

- **Slides that link themselves to your notes.** Open a PDF beside a note, and Memo finds your headings in it. Go from a
  heading to its page and from a page back to your notes, without typing a page number. Links can be corrected by hand.
- **Definitions that follow you.** Define a term once, and its meaning shows wherever you use it, in that note or another.
- **Notes that run.** Python, Java, C, C++, JavaScript, TypeScript, R, SQL, Swift, Ruby, Julia, OCaml, HTML and
  terminal blocks run in the note. Graphs are interactive, in 2D and 3D, and diagrams are drawn by dragging.
- **Math throughout.** LaTeX equations show as you write them, and can be numbered and referred to.
- **Files that stay organized.** Images and PDFs are named and filed by subject, and links follow notes that move.
- **Yours to keep.** Notes are ordinary Markdown files in a folder you choose. There is no account, and matching PDFs and
  reading scans and handwriting happen on your Mac.

There are also tags, links between notes, search, an outline, version history and PDF export. If you use Claude, you can let its
Mac app read the notes you choose, and never change them.

The first launch helps you set up, and a Welcome note shows how everything works.

## Install

Memo needs macOS 15 or later and Apple's command line tools. For now it is built from source:

    ./build.sh --install

Code blocks use the languages installed on your Mac and run with your full permissions, so only run code you trust.

## Develop

    ./test.sh              # everything; run it after every change
    ./test.sh fast         # only the Markdown and typing rules
    ./test.sh images       # only app tests with "images" in their area or name

Changing the editor and testing need Node. The app tests also expect Python with pandas and matplotlib, Java and R. They run off
screen on temporary folders and never touch your notes.

| Folder | What is in it |
| --- | --- |
| `Sources/Memo` | the app, in AppKit and SwiftUI, and its tests |
| `Sources/Memo/Documents` | reading PDFs, matching them with notes, and the viewer |
| `Sources/MemoConnector` | the connector for Claude; `Sources/MemoShared` is what it shares with the app |
| `web` | the editor page, built with CodeMirror, KaTeX and MathLive into `Resources/web` |
| `Resources/kernels` | the programs that run code blocks, explained in `PROTOCOL.md` |

## License

MIT
