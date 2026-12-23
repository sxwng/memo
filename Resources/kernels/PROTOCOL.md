# How Memo talks to a language session

Each session is one long-running process per language per open note. Memo writes lines to its standard input:

    \x1e<token>\trun\t<path of a file holding the block's code>\n

The file is called `block-<the block's id>-<a new id>`: a block that is run again keeps its own.

While a block runs, any other line on standard input is text the person typed for the program.

The session prints normally; those bytes are shown as they are. Anything richer is a frame on standard output:

    \x1e<token>\t<type>\t<argument>\x1e

`image`, `html`, `result`, `error` and `input` carry the path of a file with the content (a PNG, or UTF-8 text) in
MEMO_DIR. `done` carries `ok` or `error` and ends the block; it is also written to standard error so Memo knows both
streams are finished. The token is in MEMO_TOKEN, and differs per session, so a program's output can't imitate a frame.

C and C++ have no session: each block is compiled and run as a program (`Sources/Memo/CppProgram.swift`). The SQL session is
Memo itself (`Sources/Memo/SQLSession.swift`). Swift's, in `swift/`, is built when a note first needs it.
OCaml's is a script for OCaml's own toplevel, which does the reading and running.

The terminal's session, `kernel.zsh`, works the same way. The commands in `terminal/` come first on its PATH: they send
npm's packages to Memo's own place, and explain why something isn't done.
