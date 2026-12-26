This is a note like any other. Try things out in it, and delete it when you're done. Help → Welcome Note brings it back.

## Writing

Notes format as you type. Click a line to see its symbols, and click away to hide them.

- Type `**bold**`, `*italic*`, `==highlight==` or `~~strikethrough~~`, or use the buttons above the note.
- For another color, choose one from the list that appears after you type `==`, or beside the highlighter button: ==🟢green==, ==🔵blue==.
- Start a line with `# ` for a heading. The arrow beside a heading collapses what is under it.
- Start a line with `- ` for a list, `1. ` for a numbered one, and `[-] ` for a checkbox.
- Type `-->` and then a space: it becomes →. Settings → Replacements lists the others.

[-] Tick this box

Equations use LaTeX: $E = mc^2$, or on lines of their own:

$$
\int_0^1 x^2 \, dx = \frac{1}{3} \label{area}
$$

A `\label{name}` in an equation numbers it. To refer to it, type `[#` and choose it from the list: [#area] is the area under a parabola. Rest the pointer on the number to see the equation.

Link to another note by putting its name in brackets, like [Welcome to Memo]. Add # and a heading to go to one part of a note: [#Graphs] is in this one. When other notes link to the one you're in, the bar at the bottom lists them.

Type # and a word for a tag, like #tutorial. Click it to find every note that has it.

Put two colons after a word or symbol to say what it means:

Derivative, $f'$:: how fast a function changes at each point

Then rest the pointer on it anywhere, in this note or another: the derivative of $f(x) = x^2$ is $f'(x) = 2x$. When two words mean the same, put a | between them, as in `one-to-one|injective:: meaning`, and each is listed as a term of its own.

The book at the right end of the bar above lists the terms this note uses and what they mean. The headings of a note are listed under Outline, below your notes in the sidebar.

Drag a PDF onto a note, such as a lecture's slides, and it opens beside it. Headings that are also in the PDF get an icon that goes to their page, and pencils beside the pages go back to your notes. If a page is wrong, open the right one and choose it on the icon's card. Memo keeps the PDFs of each subject together in a folder called `docs`, and they only link to notes of that subject.

Paste or drag in an image and it is stored in `/imgs`, Memo's centralized image storage. One you add by its web address is copied there too, and Refresh above it gets the newest version from its site.

To keep something close, right-click it and choose Star. Starred notes, folders and PDFs are listed at the top of the sidebar, where you can drag them into any order. Right-click a title there, such as Outline, to choose what the sidebar shows.

When you are done with a note or folder, right-click it and choose Archive. It leaves the sidebar, but nothing is erased: Search still finds it, and it can be put back.

| Shortcut | Does |
| --- | --- |
| ⌘N | New note |
| ⌘F | Find in the note and the PDF beside it |
| ⇧⌘F | Search all notes |
| ⌘Y | Version history |
| ⌘, | Settings |

## Code

Click in the block and press ⌘↩ to run it. Variables carry over to the next block of the same language.

```python
name = "Memo"
print(f"Hello from {name}!")
```

```python
print(name.upper(), 2 ** 10)
```

Python, Java, C, C++, JavaScript, TypeScript, R, SQL, Swift, Ruby, Julia, OCaml, HTML and terminal blocks all run here. If one says a program is missing, Settings → Code tells you where to get it. Code can do anything you can do on this Mac, so read a block before you run it if someone else wrote it.

## Graphs

Lines are typed as math: `/` starts a fraction, `^` a power, and → steps out of it. Drag the slider, drag the graph to move it, and pinch to zoom.

```graph
a = 1 [0, 3]
y = a sin x
y = x^2 / 4
```

## Diagrams

Double-click an empty place to add a box, and drag the dot on a box's side to another box to connect them.

```diagram
idea: An idea {round, purple}
note: A note {blue}
done: Done {green}
idea -> note: write it down
note -> done
```

## Where things are kept

Every note is an ordinary `.md` file in the Memos folder, which Settings → Storage shows. Graphs and diagrams also get a picture beside them, so other apps and devices can show them.
