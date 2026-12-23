// Closing brackets and quotes, finding mistakes in LaTeX, and what a collapsed heading hides.
import test from "node:test";
import assert from "node:assert/strict";
import { EditorState, EditorSelection } from "@codemirror/state";
import { ensureSyntaxTree } from "@codemirror/language";
import { memoMarkdown } from "../src/syntax.js";
import { closers, typePair, deletePair, wrapSelection } from "../src/pairs.js";
import { mathProblem, unfinishedMath } from "../src/math.js";
import { sectionOf } from "../src/folds.js";

/** Types `keys` into `start` ("¦" is the cursor; "⌫" deletes) and returns the result with the cursor marked. */
function typed(start, keys, language = null, pairing = true) {
  const at = start.indexOf("¦");
  let state = EditorState.create({ doc: start.replace("¦", ""), selection: EditorSelection.cursor(at), extensions: [closers] });
  for (const key of keys) {
    const { from, to } = state.selection.main;
    let spec;
    if (key == "⌫") spec = deletePair(state) || { changes: { from: from - 1, to } };
    else spec = wrapSelection(state, from, to, key, language, pairing) || (pairing && typePair(state, from, to, key, language)) || { changes: { from, to, insert: key }, selection: { anchor: from + 1 } };
    state = state.update(spec).state;
  }
  const head = state.selection.main.head, text = state.doc.toString();
  return text.slice(0, head) + "¦" + text.slice(head);
}
const cases = (language, list) => { for (const [start, keys, want] of list) assert.equal(typed(start, keys, language), want, `${start} + ${keys}`); };

test("brackets and quotes close in text, and closing ones are typed over", () => {
  cases(null, [
    ["¦", "(", "(¦)"], ["¦", "[", "[¦]"], ["¦", "{", "{¦}"], ["¦", "<", "<¦>"], ["¦", '"', '"¦"'], ["¦", "`", "`¦`"], ["¦", "$", "$¦$"],
    ["¦", "(a [b] {c} \"d\") e", '(a [b] {c} "d") e¦'], ["¦", "`x` y", "`x` y¦"], ["¦", "$x$ y", "$x$ y¦"], ["¦", "[[Note]]", "[[Note]]¦"],
    ["¦", "- [ ] a", "- [ ] a¦"], ["¦", "(1) a", "(1) a¦"],
  ]);
});

test("symbols that aren't opening anything are left alone", () => {
  cases(null, [
    ["¦", "don't", "don't¦"], ["¦", "a < b", "a < b¦"], ["¦", "x <= y", "x <= y¦"], ["¦", "I <3 it", "I <3 it¦"], ["¦", "<- go", "<- go¦"],
    ["¦", "costs $5 or $10", "costs $5 or $10¦"], ["¦", "6\" tall", "6\" tall¦"], ["¦word", "(", "(¦word"], ["¦word", '"', '"¦word'],
    ["¦", "\\(", "\\(¦"], ["¦", "\\$", "\\$¦"], ["¦", "a\\[b", "a\\[b¦"], ["¦", ":) x)", ":) x)¦"],
  ]);
});

test("code fences and equation blocks can still be typed", () => {
  cases(null, [["¦", "```", "```¦"], ["¦", "```py", "```py¦"], ["¦", "$$", "$$¦"]]);
});

test("only a closing symbol that was added is typed over", () => {
  cases(null, [["(a¦)", ")", "(a)¦)"], ["¦", "(a)", "(a)¦"], ["¦", "(a))", "(a))¦"]]);
});

test("delete removes an empty pair, and only an empty one", () => {
  cases(null, [["¦", "(⌫", "¦"], ["¦", "[[⌫", "[¦]"], ["¦", "(a⌫⌫", "¦"], ["(a¦)", "⌫", "(¦)"], ["a¦b", "⌫", "¦b"]]);
  assert.equal(deletePair(EditorState.create({ doc: "()" })), null, "at the very start there is nothing to delete");
});

test("pairs in code depend on the language", () => {
  cases("python", [["¦", "f(x[0])", "f(x[0])¦"], ["¦", "s = 'a'", "s = 'a'¦"], ["¦", 'f"{x}"', 'f"{x}"¦'], ["¦", '"""', '"""¦"""'], ["¦", '"""a"""', '"""a"""¦'], ["¦", '""', '""¦'], ["¦", "a<b", "a<b¦"]]);
  cases("cpp", [["¦", "#include <map>", "#include <map>¦"], ["¦", "std::vector<int> v", "std::vector<int> v¦"], ["¦", "a<b", "a<b¦"], ["¦", "cout << x", "cout << x¦"], ["¦", "template<", "template<¦>"]]);
  cases("c", [["¦", "#include <stdio.h>", "#include <stdio.h>¦"], ["¦", "map<b", "map<b¦"]]);
  cases("typescript", [["¦", "Array<number> a", "Array<number> a¦"], ["¦", "function f<", "function f<¦>"], ["¦", "i<n", "i<n¦"]]);
  cases("swift", [["¦", "Set<", "Set<¦>"], ["¦", "i<n", "i<n¦"]]);
  cases("java", [["¦", "List<String> a", "List<String> a¦"], ["¦", "List<", "List<¦>"], ["¦", "i<n", "i<n¦"], ["¦", "N<", "N<¦"]]);
  cases("html", [["¦", "<p>", "<p>¦"], ["¦", "<", "<¦>"]]);
  cases("js", [["¦", "a<b", "a<b¦"], ["¦", "x => {", "x => {¦}"], ["¦", "`${", "`${¦}`"]]);
  cases("rust", [["¦", "fn f<'a>(x: &'a str)", "fn f<'a>(x: &'a str)¦"], ["¦", "Vec<", "Vec<¦>"], ["¦", '"a"', '"a"¦'], ["¦", "i<n", "i<n¦"]]);
  cases("ocaml", [["¦", "type 'a t", "type 'a t¦"], ["¦", "[`A]", "[`A]¦"]]);
  cases("julia", [["¦", "A' * (B)'", "A' * (B)'¦"], ["¦", "c = 'a'", "c = 'a'¦"], ["¦", "Vector{Int}", "Vector{Int}¦"], ["¦", "a<b", "a<b¦"]]);
  cases("scheme", [["¦", "'(1 2)", "'(1 2)¦"]]);
  cases("verilog", [["¦", "4'b0011", "4'b0011¦"], ["¦", "`define", "`define¦"]]);
  cases("latex", [["¦", "``a''", "``a''¦"], ["¦", "\\textbf{a}", "\\textbf{a}¦"]]);
  cases("matlab", [["¦", "disp('a')", "disp('a')¦"], ["¦", "B = [1 2]';", "B = [1 2]';¦"], ["¦", "A' * A(1)'", "A' * A(1)'¦"]]);
  cases("", [["¦", "(", "(¦)"], ["¦", "$", "$¦"]]);
});

test("in equations only brackets pair", () => {
  cases("math", [["$¦$", "\\frac{1}{2}", "$\\frac{1}{2}¦$"], ["$¦$", "a<b", "$a<b¦$"], ["$¦$", "\\{", "$\\{¦$"], ["$¦$", "\\left(x\\right)", "$\\left(x\\right)¦$"], ["$¦$", "f'", "$f'¦$"]]);
});

test("turned off, nothing is added", () => {
  for (const keys of ["(", "[", "{", "<", '"', "`", "$"]) assert.equal(typed("¦", keys, null, false), keys + "¦");
});

test("typing a symbol over a selection wraps it", () => {
  const wrap = (key, language, pairing, text = "word") => {
    const state = EditorState.create({ doc: text, selection: { anchor: 0, head: text.length }, extensions: [closers] });
    const spec = wrapSelection(state, 0, text.length, key, language, pairing);
    return spec && state.update(spec).state.doc.toString();
  };
  assert.equal(wrap("(", null, true), "(word)");
  assert.equal(wrap("(", null, false), null);
  assert.equal(wrap("*", null, false), "*word*", "formatting doesn't depend on the setting");
  assert.equal(wrap("*", "python", true), null);
  assert.equal(wrap("_", "math", true), null);
  assert.equal(wrap("{", "math", true), "{word}");
  assert.equal(wrap("'", "python", true), "'word'");
  assert.equal(wrap("(", null, true, "a\nb"), null);
});

const bad = (tex, display = false) => { const p = mathProblem(tex, display); return p && tex.slice(p.from, p.to); };
test("mistakes in LaTeX are found where they are", () => {
  for (const fine of ["", " ", "x^2", "\\frac{1}{2}", "\\text{é}", "\\alpha"]) assert.equal(bad(fine), null, fine);
  assert.equal(bad("a + \\notacmd x"), "\\notacmd");
  assert.equal(bad("  \\notacmd x "), "\\notacmd", "spaces in front don't move it");
  assert.equal(bad("x^2^3"), "^");
  assert.equal(bad("a & b"), "&");
  assert.equal(bad("\\frac{1"), "\\frac{1", "something missing at the end marks all of it");
  assert.equal(bad("\\sqrt{x}}"), "}");
  assert.equal(bad("a &= b \\\\ c &= d", true), null, "alignment works without \\begin{aligned}");
  assert.equal(bad("\na &= \\oops \\\\ c &= d\n", true), "\\oops");
  assert.ok(mathProblem("\\notacmd", false).message.includes("\\notacmd"));
});

test("an equation being typed is recognized before it is closed", () => {
  for (const [text, at] of [["a $x", 2], ["a $\\frac{1", 2], ["$x$ and $y", 8], ["$$x", 0]]) assert.equal(unfinishedMath(text), at, text);
  for (const text of ["", "$", "costs $5", "$ 5", "$x$", "$x$ and", "\\$x", "`$x", "`$x`", "$$x$$"]) assert.equal(unfinishedMath(text), -1, text);
});

test("a heading's section runs to the next heading of its level or above", () => {
  const section = (doc, n = 1) => {
    const state = EditorState.create({ doc, extensions: [memoMarkdown] });
    ensureSyntaxTree(state, doc.length, 1000);
    const s = sectionOf(state, state.doc.line(n));
    return s && doc.slice(s.from, s.to);
  };
  assert.equal(section("# a\none\n## b\ntwo\n# c\nthree"), "\none\n## b\ntwo");
  assert.equal(section("# a\none\n## b\ntwo\n# c\nthree", 3), "\ntwo");
  assert.equal(section("## a\none\n# b"), "\none");
  assert.equal(section("# a\none\n\n\n# b"), "\none", "blank lines before the next heading stay");
  assert.equal(section("# a\n# b"), null);
  assert.equal(section("# a"), null);
  assert.equal(section("# a\n\n"), null);
  assert.equal(section("text\nmore"), null);
  assert.equal(section("# a\n```python\n# not a heading\n```\nend\n# b"), "\n```python\n# not a heading\n```\nend");
  assert.equal(section("```python\n# not a heading\nx\n```", 2), null);
});
