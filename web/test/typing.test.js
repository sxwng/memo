// What happens while typing: Return, Tab, Delete, and the formatting commands.
import test from "node:test";
import assert from "node:assert/strict";
import { EditorState } from "@codemirror/state";
import { after, enter, command, editor as editorAt } from "./helpers.js";

const table = (run, rows) => { for (const [from, to, times] of rows) assert.equal(after(run, from, times), to, JSON.stringify(from)); };

test("Return continues every kind of list", () => table(enter, [
  ["- a¦", "- a\n- ¦"],
  ["* a¦", "* a\n* ¦"],
  ["1. a¦", "1. a\n2. ¦"],
  ["1) a¦", "1) a\n2) ¦"],
  ["(1) a¦", "(1) a\n(2) ¦"],
  ["[1] a¦", "[1] a\n[2] ¦"],
  ["9. a¦", "9. a\n10. ¦"],
  ["[-] a¦", "[-] a\n[-] ¦"],
  ["[x] done¦", "[x] done\n[-] ¦"],
  ["- [x] done¦", "- [x] done\n- [ ] ¦"],
  ["    - deep¦", "    - deep\n    - ¦"],
  ["> said¦", "> said\n> ¦"],
]));

test("Return in the middle of an item splits it", () => table(enter, [
  ["- one¦ two", "- one\n- ¦ two"],
  ["1. a¦\n2. b", "1. a\n2. ¦\n3. b"],
]));

test("Return on an empty item steps out, then ends the list", () => table(enter, [
  ["- a\n- ¦", "- a\n¦"],
  ["- a\n    - ¦", "- a\n- ¦"],
  ["- a\n    - ¦", "- a\n¦", 2],
  ["> ¦", "¦"],
  ["[-] ¦", "¦"],
]));

test("Return on an empty item ends it from anywhere on its line, without a new line", () => table(enter, [
  ["- a\n¦- ", "- a\n¦"],
  ["- a\n-¦ ", "- a\n¦"],
  ["1. a\n¦2. ", "1. a\n¦"],
  ["- a\n    ¦- ", "- a\n¦- "],
  ["- [ ] a\n¦- [ ] ", "- [ ] a\n¦"],
  ["¦> ", "¦"],
  // Before an item with text, Return is an ordinary one, which pushes the item down.
  ["- a\n¦- b", "not handled"],
]));

/** Deletes the text between the two ¦ as Delete would, in an editor that renumbers lists. */
function remove(text, userEvent = "delete.selection") {
  const [a, , c] = text.split("¦"), from = a.length, to = from + text.split("¦")[1].length;
  const state = EditorState.create({ doc: text.replaceAll("¦", ""), extensions: [command.renumberLists] });
  return state.update({ changes: { from, to }, userEvent }).state.doc.toString();
}

test("deleting numbered items moves the later ones up", () => {
  for (const [from, to] of [
    ["1. a\n¦2. b\n¦3. c\n4. d", "1. a\n2. c\n3. d"],
    ["¦1. a\n¦2. b\n3. c", "1. b\n2. c"],
    ["1. a¦\n2. b¦\n3. c", "1. a\n2. c"],
    ["1. a\n¦2. b\n3. c\n¦4. d", "1. a\n2. d"],
    ["5) a\n¦6) b\n¦7) c", "5) a\n6) c"],
    ["(1) a\n¦(2) b\n¦(3) c", "(1) a\n(2) c"],
    ["1. a\n    1. x\n¦    2. y\n¦    3. z\n2. b", "1. a\n    1. x\n    2. z\n2. b"],
    ["1. a\n¦2. b\n¦    1. in\n3. c", "1. a\n    1. in\n2. c"],
    ["1. a\n¦2. b\n¦3. c\n\n1. other", "1. a\n2. c\n\n1. other"],
  ]) assert.equal(remove(from), to, JSON.stringify(from));
});

test("numbers someone chose, and edits that remove no line, are left alone", () => {
  assert.equal(remove("1. a\n¦2. b\n¦5. own"), "1. a\n5. own");
  assert.equal(remove("1. a\n2. ¦b¦\n3. c"), "1. a\n2. \n3. c");
  assert.equal(remove("1. a\n¦2¦. b\n3. c"), "1. a\n. b\n3. c");
  assert.equal(remove("1. a\n¦2. b\n¦3. c", "undo"), "1. a\n3. c", "undo puts back exactly what was");
});

test("later numbers shift only within their own list", () => {
  table(enter, [
    ["(1) a¦\n(2) b\n(3) c", "(1) a\n(2) ¦\n(3) b\n(4) c"],
    ["1. a¦\n    1. in\n2. b", "1. a\n2. ¦\n    1. in\n3. b"],
    ["1. a¦\n\n2. separate", "1. a\n2. ¦\n\n2. separate"],
    ["1. a¦\n2) other style", "1. a\n2. ¦\n2) other style"],
    ["1. a¦\n5. own count", "1. a\n2. ¦\n5. own count"],
  ]);
});

test("Return after headings and plain text starts plain", () => table(enter, [
  ["# T¦", "# T\n¦"], ["text¦", "text\n¦"], ["¦", "\n¦"], ["    in¦", "    in\n    ¦"],
]));

test("Return closes code and equations", () => {
  table(enter, [
    ["```python¦", "```python\n¦\n```"],
    ["```¦", "```\n¦\n```"],
    ["$$¦", "$$\n¦\n$$"],
    ["a\n$$¦\nb", "a\n$$\n¦\n$$\nb"],
  ]);
  // Already closed: only a new line.
  assert.equal(after(enter, "```python¦\nx\n```"), "```python\n¦\nx\n```");
});

test("Return in code keeps and adds indentation", () => table(enter, [
  ["```python\nif x:¦\n```", "```python\nif x:\n    ¦\n```"],
  ["```python\nif x:  # why¦\n```", "```python\nif x:  # why\n    ¦\n```"],
  ["```python\n    y = 1¦\n```", "```python\n    y = 1\n    ¦\n```"],
  ["```cpp\nint main() {¦}\n```", "```cpp\nint main() {\n    ¦\n}\n```"],
  ["```java\nlabel:¦\n```", "```java\nlabel:\n¦\n```"],
  ["```ruby\ndef sq(n)¦\n```", "```ruby\ndef sq(n)\n    ¦\n```"],
  ["```ruby\n3.times do |i|¦\n```", "```ruby\n3.times do |i|\n    ¦\n```"],
  ["```ruby\ndef a; 1; end¦\n```", "```ruby\ndef a; 1; end\n¦\n```"],
  ["```julia\nfunction sq(n)¦\n```", "```julia\nfunction sq(n)\n    ¦\n```"],
  ["```jl\nfor i in a[2:end]  # all¦\n```", "```jl\nfor i in a[2:end]  # all\n    ¦\n```"],
  ["```julia\nmap(x) do y¦\n```", "```julia\nmap(x) do y\n    ¦\n```"],
  ["```julia\nmutable struct P¦\n```", "```julia\nmutable struct P\n    ¦\n```"],
  ["```julia\nif a; b; end¦\n```", "```julia\nif a; b; end\n¦\n```"],
  ["```julia\nformat = 1¦\n```", "```julia\nformat = 1\n¦\n```"],
  ["```ocaml\nlet sq x =¦\n```", "```ocaml\nlet sq x =\n    ¦\n```"],
  ["```ml\n  | [] ->  (* none *)¦\n```", "```ml\n  | [] ->  (* none *)\n      ¦\n```"],
  ["```ocaml\nmatch x with¦\n```", "```ocaml\nmatch x with\n¦\n```"],
  ["```ocaml\nlet y = 1 in¦\n```", "```ocaml\nlet y = 1 in\n¦\n```"],
  ["```python\n- not a list¦\n```", "```python\n- not a list\n¦\n```"],
]));

test("Tab and Shift-Tab", () => {
  table(command.smartTab(() => 4, false), [
    ["- a¦", "    - a¦"],
    ["¦text", "    ¦text"],
    ["text¦", "text    ¦"],
    ["¦a\nb¦", "    ¦a\n    b¦"],
    ["```js\nab¦\n```", "```js\nab  ¦\n```"],
    ["```js\n¦a\n\nb¦\n```", "```js\n    ¦a\n\n    b¦\n```"],
  ]);
  table(command.smartTab(() => 2, false), [["```js\n¦x\n```", "```js\n  ¦x\n```"]]);
  table(command.smartTab(() => 4, true), [
    ["        - a¦", "    - a¦"],
    ["- a¦", "- a¦"],
    ["  - a¦", "- a¦"],
    ["```js\n      x¦\n```", "```js\n    x¦\n```"],
  ]);
});

test("Delete removes a whole marker or one level", () => {
  table(command.smartBackspace(() => 4), [
    ["- ¦a", "¦a"],
    ["[-] ¦a", "¦a"],
    ["    ¦a", "¦a"],
    ["# ¦a", "¦a"],
    ["```js\n        ¦x\n```", "```js\n    ¦x\n```"],
    ["- a¦", "not handled"],
    ["¦", "not handled"],
  ]);
});

test("formatting wraps, and the same command undoes it", () => {
  for (const mark of ["**", "*", "__", "==", "~~", "`"]) {
    const run = command.wrapWith(mark);
    assert.equal(after(run, "a ¦word¦ b"), `a ${mark}¦word¦${mark} b`, mark);
    assert.equal(after(run, "a ¦word¦ b", 2), "a ¦word¦ b", mark + " twice");
    assert.equal(after(run, "a wo¦rd b"), `a ${mark}wo¦rd${mark} b`, mark + " on the word at the cursor");
    assert.equal(after(run, `¦${mark}word${mark}¦`), "¦word¦", mark + " with its symbols selected");
    assert.equal(after(run, "¦"), `${mark}¦${mark}`, mark + " on nothing");
  }
});

test("italic and bold can be combined", () => {
  assert.equal(after(command.wrapWith("*"), "**¦word¦**"), "***¦word¦***");
  assert.equal(after(command.wrapWith("*"), "***¦word¦***"), "**¦word¦**");
  assert.equal(after(command.wrapWith("**"), "*¦word¦*"), "***¦word¦***");
});

test("headings and lists switch between kinds", () => {
  assert.equal(after(command.heading(1), "a¦"), "# a¦");
  assert.equal(after(command.heading(1), "a¦", 2), "a¦");
  assert.equal(after(command.heading(3), "# a¦"), "### a¦");
  assert.equal(after(command.heading(0), "## a¦"), "a¦");
  assert.equal(after(command.heading(2), "- a¦"), "## a¦");
  assert.equal(after(command.list("bullet"), "¦a\nb¦"), "- ¦a\n- b¦");
  assert.equal(after(command.list("number"), "¦a\n\nb¦"), "1. ¦a\n\n2. b¦");
  assert.equal(after(command.list("check"), "- a¦"), "[-] a¦");
  assert.equal(after(command.list("check"), "a¦", 2), "a¦");
  assert.equal(after(command.quote, "¦a\nb¦", 2), "¦a\nb¦");
});

test("inserting blocks", () => {
  assert.equal(after(command.insertCode("python"), "¦"), "```python\n¦\n```\n");
  assert.equal(after(command.insertCode("python"), "text¦"), "text\n```python\n¦\n```\n");
  assert.equal(after(command.insertCode("python"), "¦x = 1¦"), "```python\nx = 1¦\n```");
  assert.equal(after(command.insertMath, "a ¦x¦"), "a $¦x¦$");
  assert.match(after(command.insertTable, "t¦"), /^t\n\| ¦Column 1 \| Column 2 \|\n\| --- \| --- \|\n/);
});

test("where code starts and ends", () => {
  const inside = (text) => { const v = editorAt(text); return !!command.codeAt(v.state, v.state.selection.main.head); };
  assert.deepEqual(["```js\n¦x\n```", "```js¦\nx\n```", "```js\nx\n```¦", "a¦\n```js\nx\n```", "```js\nx¦"].map(inside), [true, false, false, false, true]);
});
