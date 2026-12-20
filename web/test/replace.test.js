// Text replacement: what is replaced, what isn't, and how it behaves while typing.
import test, { beforeEach } from "node:test";
import assert from "node:assert/strict";
import { EditorState, EditorSelection } from "@codemirror/state";
import { history, undo, redo } from "@codemirror/commands";
import { ensureSyntaxTree } from "@codemirror/language";
import { memoMarkdown } from "../src/syntax.js";
import { closers, typePair } from "../src/pairs.js";
import { unfinishedMath } from "../src/math.js";
import { findReplacement, replacementBefore, replaced, setReplacements } from "../src/replace.js";

const LIST = [["-->", "→"], ["->", "→"], ["<--", "←"], ["<-->", "↔"], ["<->", "↔"], ["==>", "⇒"], ["=>", "⇒"], ["<==", "⇐"], ["<==>", "⇔"], ["<=>", "⇔"], ["!=", "≠"], ["<=", "≤"], [">=", "≥"], ["~=", "≈"], ["+/-", "±"],
  ["--", "—"], ["...", "…"], ["(c)", "©"], ["(C)", "©"], ["(r)", "®"], ["(tm)", "™"], ["1/2", "½"], ["omw", "on my way"], [":joy:", "😂"], [":)", "🙂"], ["brb", "be right back"]];
beforeEach(() => setReplacements(LIST));

/** Types into an editor the way editor.js does. "↶" is undo, "↷" redo, "⌫" delete. */
function write(keys, start = "¦") {
  const at = start.indexOf("¦");
  const view = {
    state: EditorState.create({ doc: start.replace("¦", ""), selection: EditorSelection.cursor(at), extensions: [history(), closers, replaced, memoMarkdown] }),
    dispatch(spec) { this.state = (spec.state ? spec : this.state.update(spec)).state; ensureSyntaxTree(this.state, this.state.doc.length, 1000); },
  };
  view.dispatch = view.dispatch.bind(view);
  ensureSyntaxTree(view.state, view.state.doc.length, 1000);
  for (const key of keys) {
    const { from } = view.state.selection.main, line = view.state.doc.lineAt(from);
    if (key == "↶") { undo(view); continue; }
    if (key == "↷") { redo(view); continue; }
    if (key == "⌫") { view.dispatch({ changes: { from: from - 1, to: from }, userEvent: "delete.backward" }); continue; }
    const found = replacementBefore(view.state, from, key);
    const pair = typePair(view.state, from, from, key, unfinishedMath(line.text.slice(0, from - line.from)) >= 0 ? "math" : null);
    view.dispatch(pair || { changes: { from, insert: key }, selection: { anchor: from + key.length }, userEvent: "input.type" });
    if (found) { const { typed, ...spec } = found; view.dispatch(spec); }
  }
  return view.state.doc.toString();
}
const becomes = (list) => { for (const [typed, want] of list) assert.equal(write(typed), want, typed); };
const stays = (list) => { for (const typed of list) assert.equal(write(typed).replace(/(?<=\S)[)\]`$]+$/, ""), typed.replace(/(?<=\S)[)\]`$]+$/, ""), typed); };

test("arrows and symbols, once something follows them", () => {
  becomes([["a --> b", "a → b"], ["a -> b", "a → b"], ["a <-- b", "a ← b"], ["a <--> b", "a ↔ b"], ["a <-> b", "a ↔ b"], ["p ==> q", "p ⇒ q"], ["p => q", "p ⇒ q"], ["p <== q", "p ⇐ q"], ["p <==> q", "p ⇔ q"], ["p <=> q", "p ⇔ q"],
    ["x != y", "x ≠ y"], ["x <= y", "x ≤ y"], ["x >= y", "x ≥ y"], ["x ~= y", "x ≈ y"], ["5 +/- 1", "5 ± 1"], ["wait... what", "wait… what"], ["one -- two", "one — two"],
    ["(c) 2026", "© 2026"], ["(C) 2026", "© 2026"], ["Memo(tm) x", "Memo(tm) x"], ["Memo (tm) x", "Memo ™ x"], ["1/2 cup", "½ cup"]]);
  assert.equal(write("a -->"), "a -->", "not before it is complete");
});

test("without spaces around them", () => {
  becomes([["a-->b", "a→b"], ["x<=5", "x≤5"], ["a!=b", "a≠b"], ["well...but", "well…but"], ["one--two", "one—two"], ["a-->(b)", "a→(b)"], ["a<->b", "a↔b"]]);
});

test("at a line's end and before punctuation", () => {
  becomes([["a -->\nb", "a →\nb"], ["so on...\n", "so on…\n"], ["(see -->)", "(see →)"], ["1/2, 1/2.", "½, ½."], ["omw!", "on my way!"], ["\"a ->\"", "\"a →\""], ["- a --> b", "- a → b"], ["# a --> b", "# a → b"], ["--> b", "→ b"], ["> a --> b", "> a → b"]]);
});

test("longer rows of symbols aren't arrows", () => {
  stays(["a ---> b", "a ----> b", "a ===> b", "a <--- b", "a === b", "a == b", "a >>= b", "a .... b", "<!-- note --> x", "a <!--> b", "a|-->|b", "x =<= y"]);
});

test("dividers, tables and options keep their dashes", () => {
  stays(["-- x", "--- x", "---\n", "| -- | -- |\n", "| --- | --- |\n", "|--|--|\n", "run it with --help now", "git --version", "- -- x"]);
  assert.equal(write("|\n", "| a | b |\n| --- | --- ¦"), "| a | b |\n| --- | --- |\n");
});

test("words and numbers they are only part of", () => {
  stays(["f(c) = 2", "log(r) x", "11/2 x", "1/22 x", "1/2/2026 x", "2026/1/2 x", "3.1/2 x", "zomw x", "omwx y", "cbrb x", "a1/2 x"]);
});

test("(c) that counts on from (b)", () => {
  stays(["(a) one, (b) two, (c) three", "(a) one\n(b) two\n(c) three", "(q) x (r) y"]);
  becomes([["(a) one\n\nMemo (c) me", "(a) one\n\nMemo © me"]]);
});

test("not in code, equations, links or addresses, nor after a backslash", () => {
  stays(["`a --> b` x", "`a --> b", "$a --> b", "$a -> b$ x", "https://a.com/b--c d", "https://a.com/-->b c", "www.a.com/b...c d", "\\--> x", "\\(c) x"]);
  for (const start of ["```js\n¦\n```", "```\n¦\n```", "```diagram\n¦\n```", "$$\n¦\n$$"]) assert.equal(write("a --> b != c", start), start.replace("¦", "a --> b != c"));
  assert.equal(write("`a` --> b"), "`a` → b", "after code it works again");
  assert.equal(write("[Folder/a -- b] "), "[Folder/a -- b] ", "a note's name");
});

test("undo brings back what was typed, and leaves it alone", () => {
  assert.equal(write("a --> ↶"), "a --> ");
  assert.equal(write("a --> ↶⌫ "), "a --> ", "also when the space is typed again");
  assert.equal(write("a --> ↶b --> c"), "a --> b → c", "only there");
  assert.equal(write("a --> ↶↷"), "a → ");
  assert.equal(write("a --> b↶↶"), "a --> ", "what came after first");
  assert.equal(write("a→b --> ⌫⌫--> c"), "a→b → c");
});

test("your own: words, codes and capitals", () => {
  becomes([["omw now", "on my way now"], ["Omw now", "On my way now"], ["OMW now", "OMW now"], ["ha :joy: ha", "ha 😂 ha"], ["ok :) yes", "ok 🙂 yes"], ["brb\n", "be right back\n"]]);
  setReplacements([["a.b*", "x"], ["$5", "five"], ["é", "e-acute"], ["two words", "2w"], ["x", ""], ["w", "w w"], ["😀", "grin"]]);
  becomes([["a.b* c", "x c"], ["é c", "e-acute c"], ["two words c", "2w c"], ["w c", "w w c"], ["😀 c", "grin c"]]);
});

test("one that begins another waits for it", () => {
  setReplacements([[":)", "🙂"], [":)!", "😃"], ["br", "bread"], ["br.", "brother"]]);
  becomes([["a :)! b", "a 😃 b"], ["a :) b", "a 🙂 b"], ["br x", "bread x"], ["br. x", "brother x"], ["br, x", "bread, x"]]);
});

test("off, or with nothing listed, nothing happens", () => {
  setReplacements([]);
  assert.equal(findReplacement("a -->", " "), null);
  assert.equal(write("a --> b ... (c) "), "a --> b ... (c) ");
});
