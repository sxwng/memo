// Turning typed math into equations: what is math, what isn't, and how it behaves while typing.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { EditorState, EditorSelection } from "@codemirror/state";
import { history, undo, redo } from "@codemirror/commands";
import { ensureSyntaxTree } from "@codemirror/language";
import { memoMarkdown } from "../src/syntax.js";
import { findMath, autoMath, mathBefore } from "../src/automath.js";
import { closers, typePair } from "../src/pairs.js";
import { mathProblem, unfinishedMath } from "../src/math.js";

/** `text` with what would be converted at its end. */
const shown = (text) => { const r = findMath(text); return r ? `${text.slice(0, r.from)}$${r.latex}$${text.slice(r.to)}` : text; };
const becomes = (list) => { for (const [typed, want] of list) assert.equal(shown(typed), want, typed); };
const stays = (list) => { for (const typed of list) assert.equal(shown(typed), typed); };

/** Types into an editor with the setting on, the way editor.js does. "\n" is Return, "↶" undo, "↷" redo, "⌫" delete. */
function write(keys, start = "¦", pairing = true) {
  const at = start.indexOf("¦");
  const view = {
    state: EditorState.create({ doc: start.replace("¦", ""), selection: EditorSelection.cursor(at), extensions: [history(), closers, autoMath, memoMarkdown] }),
    dispatch(spec) { this.state = (spec.state ? spec : this.state.update(spec)).state; ensureSyntaxTree(this.state, this.state.doc.length, 1000); },
  };
  view.dispatch = view.dispatch.bind(view);
  ensureSyntaxTree(view.state, view.state.doc.length, 1000);
  for (const key of keys) {
    const { from } = view.state.selection.main, line = view.state.doc.lineAt(from);
    if (key == "↶") { undo(view); continue; }
    if (key == "↷") { redo(view); continue; }
    if (key == "⌫") { view.dispatch({ changes: { from: from - 1, to: from }, userEvent: "delete.backward" }); continue; }
    const language = unfinishedMath(line.text.slice(0, from - line.from)) >= 0 ? "math" : null;
    const pair = pairing && typePair(view.state, from, from, key, language);
    if (pair) { view.dispatch(pair); continue; }
    const math = " \n".includes(key) && mathBefore(view.state, from);
    view.dispatch({ changes: { from, insert: key }, selection: { anchor: from + 1 }, userEvent: "input.type" });
    if (math) view.dispatch(mathBefore(view.state, from));
  }
  return view.state.doc.toString();
}
const writes = (list) => { for (const [keys, want, start] of list) assert.equal(write(keys, start), want, JSON.stringify(keys)); };

// MARK: what is math

test("powers with a number become equations", () => {
  becomes([["3^5", "$3^5$"], ["10^a", "$10^a$"], ["x^2", "$x^2$"], ["-3^2", "$-3^2$"], ["2.5^3", "$2.5^3$"], ["3 ^ 5", "$3^5$"], ["2^x", "$2^x$"], ["e^2x", "$e^2x$"], ["(1/2)^3", "$(1/2)^3$"]]);
});

test("everything that belongs in the exponent is raised", () => {
  becomes([["10^12", "$10^{12}$"], ["2^-3", "$2^{-3}$"], ["2^(n+1)", "$2^{n + 1}$"], ["2^{10}", "$2^{10}$"], ["x^(1/2)", "$x^{1/2}$"], ["2^3^2", "$2^{3^2}$"], ["2^1.5", "$2^{1.5}$"], ["2^pi", "$2^{\\pi}$"], ["x^2y", "$x^2y$"]]);
});

test("equations, inequalities and sums", () => {
  becomes([
    ["x^2 + 3x - 5 = 0", "$x^2 + 3x - 5 = 0$"], ["E = mc^2", "$E = mc^2$"], ["b^2 - 4ac = 0", "$b^2 - 4ac = 0$"], ["y = mx + 5", "$y = mx + 5$"],
    ["f(x) = 2x + 1", "$f(x) = 2x + 1$"], ["f'(x) = 2x", "$f'(x) = 2x$"], ["P(X = 2) = 0.5", "$P(X = 2) = 0.5$"], ["x=5", "$x = 5$"], ["x= 5", "$x = 5$"],
    ["2+2", "$2 + 2$"], ["2 + 2 = 4", "$2 + 2 = 4$"], ["x <= 5", "$x \\le 5$"], ["x >= 5", "$x \\ge 5$"], ["x != 5", "$x \\neq 5$"], ["0 < x < 5", "$0 < x < 5$"], ["x ≤ 5", "$x \\le 5$"],
    ["3*5", "$3 \\cdot 5$"], ["3 * 4 * 5", "$3 \\cdot 4 \\cdot 5$"], ["3 × 5", "$3 \\times 5$"], ["2 x 4 = 8", "$2 \\times 4 = 8$"], ["x = 1/2", "$x = 1/2$"], ["5-3 = 2", "$5 - 3 = 2$"], ["3 * -5", "$3 \\cdot -5$"],
  ]);
});

test("functions, subscripts, pi and numbers in all their forms", () => {
  becomes([
    ["sqrt(16) = 4", "$\\sqrt{16} = 4$"], ["log_2(8) = 3", "$\\log_2(8) = 3$"], ["sin(30)", "$\\sin(30)$"], ["sin^2(x) + cos^2(x) = 1", "$\\sin^2(x) + \\cos^2(x) = 1$"], ["2*pi*r", "$2 \\cdot \\pi \\cdot r$"],
    ["x_1", "$x_1$"], ["x_12", "$x_{12}$"], ["x_1^2", "$x_1^2$"], ["1,000 + 2,000", "$1{,}000 + 2{,}000$"], ["50% + 20%", "$50\\% + 20\\%$"], ["5! = 120", "$5! = 120$"], ["cm^2", "$\\text{cm}^2$"], ["5 cm^2", "5 $\\text{cm}^2$"],
  ]);
});

test("words, punctuation and formatting around it stay outside", () => {
  becomes([
    ["so x = 5.", "so $x = 5$."], ["(see 3^5)", "(see $3^5$)"], ["is it 3^5?", "is it $3^5$?"], ["\"3^5\",", "\"$3^5$\","], ["**3^5**", "**$3^5$**"], ["==3^5==", "==$3^5$=="], ["total = 3 + 4", "total = $3 + 4$"],
    ["- 3^5", "- $3^5$"], ["1. 3^5", "1. $3^5$"], ["# 3^5", "# $3^5$"], ["> 3^5", "> $3^5$"], ["- [ ] 3^5", "- [ ] $3^5$"], ["* 3 + 4", "* $3 + 4$"], ["costs $5 but 3^5", "costs $5 but $3^5$"],
  ]);
});

test("without a number nothing happens", () => {
  stays(["I/O", "x^n", "a^b", "a + b", "x = y", "A/B", "a_b", "x_n", "f(x) = y", "sin(x)", "and/or", "w/o", "N/A", "^_^", "a*b", "R&D", "E = mc"]);
});

test("numbers that aren't math stay as typed", () => {
  stays([
    "24/7", "12/19", "12/19/2026", "2026-12-19", "1/2", "3-5", "3-5 pages", "555-1234", "+1 555 1234", "10:30", "10:30-11:45", "10:30 + 5", "3.5.1", "v1.2", "v_1.2", "192.168.0.1", "50%", "#3", "$5", "$5 + $3", "€5 + 3", "5 + 3€",
    "3rd", "5th^2", "3pm + 2", "5px + 3px", "3D + 2D", "4K + 5K", "5x3", "2 x 4", "5'10\"", "3+", "3+ years", "18+", "5*", "5* hotel", "9 to 5", "2(3)", "3--5", "1 -> 2", "(1)", "[1]", "1.", "1)",
  ]);
});

test("names, code and little pictures stay as typed", () => {
  stays([
    "C++", "C++ 17", "A+", "F-16", "B-2", "n-1", "R2-D2", "B12", "B12 + D3", "H2 + O2", "H2O", "I <3 u", "I<3", "i <3 u", "<3", "=3", ":3", "I + 2", "the^2", "of^1", "claim^1", "size^2", "port = 8080", "id = 5", "TV + 3", "is = 5",
    "2**3", "x == 5", "x => 5", "x << 2", "i += 1", "i++", "x1 = 5", "a[0] = 5", "=2+3", "f(2, 3) = 5", "foo.com?a=1", "http://x.com/2^3", "me+2@x.com", "~/a_1/b", "file_1", "Q1 + Q2", "Step 1 > Step 2", "Python 3 > Python 2",
  ]);
});

test("unfinished and lopsided expressions wait", () => {
  stays(["3^", "^5", "3 +", "+ 3", "3 +4", "3+ 4", "3 + (4", "x =", "= 5", "2^(n+1", "sqrt(", "sqrt(4", "3 4", "3^5 4x2", "2^^3", "3 + + 4", "()^2", "x^{2"]);
});

test("only part of something that isn't math is never converted", () => {
  stays(["10:30 + 5 + 2", "3pm * 2 * 4", "size < 3 + 4", "x == 3 + 4", "B12 + 3 + 4"]);
});

// MARK: while typing

test("converts on a space or Return, not before", () => {
  writes([["3^5", "3^5"], ["3^5 ", "$3^5$ "], ["3^5\n", "$3^5$\n"], ["so 3^5 is big", "so $3^5$ is big"], ["it is 3^5. Yes", "it is $3^5$. Yes"], ["(3^5) ", "$(3^5)$ "], ["(as 2^(n+1)) ", "(as $2^{n + 1}$) "]]);
});

test("an equation keeps growing while it is typed", () => {
  writes([
    ["2 + 3 = 5 ", "$2 + 3 = 5$ "], ["x^2 + 3x - 5 = 0 ", "$x^2 + 3x - 5 = 0$ "], ["3^5 = 243, ok", "$3^5 = 243$, ok"], ["x = 5 - 3 ", "$x = 5 - 3$ "], ["x = 10^12 * 3 ", "$x = 10^{12} \\cdot 3$ "],
    ["(3 + 4 + 5)^2 = 144 ", "$(3 + 4 + 5)^2 = 144$ "], ["(about 3 + 4 of them)", "(about $3 + 4$ of them)"],
    ["3^5 and 2^3 ", "$3^5$ and $2^3$ "], ["x = 5, y = 6 ", "$x = 5$, $y = 6$ "], ["3^5 people", "$3^5$ people"], ["3^5 - that is", "$3^5$ - that is"], ["sqrt(16) + 2^3 = 12 ", "$\\sqrt{16} + 2^3 = 12$ "],
  ]);
});

test("undo brings back what was typed, and it is left alone after that", () => {
  writes([
    ["3^5 ↶", "3^5 "], ["3^5 ↶is", "3^5 is"], ["3^5 ↶⌫ ", "3^5 "], ["3^5 ↶+ 2 ", "3^5 + 2 "], ["3^5 ↶↷", "$3^5$ "], ["3^5 ↶or 2^3 ", "3^5 or $2^3$ "], ["a 3^5\n↶", "a 3^5\n"], ["3^5 + 2 ↶", "$3^5$ + 2 "],
  ]);
});

test("equations written by hand are left alone", () => {
  writes([["$3^5$ ", "$3^5$ "], ["$x$ = 5 ", "$x$ = 5 "], ["$x + 3^5 + 2$ ", "$x + 3^5 + 2$ "], ["$$x = 5$$ ", "$$x = 5$$ "], ["\\3^5 ", "\\3^5 "]]);
});

test("code, links and equation blocks are never touched", () => {
  for (const [start, line] of [["```python\n¦\n```", "x = 5 "], ["```\n¦\n```", "3^5 "], ["$$\n¦\n$$", "3^5 "], ["`¦`", "3^5 "], ["[text](¦)", "3^5 "], ["~~~\n¦\n~~~", "3^5 "]]) assert.equal(write(line, start), start.replace("¦", line), start);
  writes([["`3^5` ", "`3^5` "], ["`x = 5 + 3` and 3^5 ", "`x = 5 + 3` and $3^5$ "]]);
});

test("in the middle of a note only what is at the cursor changes", () => {
  writes([[" ", "see $3^5$ here\n2^3 stays", "see 3^5¦here\n2^3 stays"], ["3^5 ", "2^3 a $3^5$ b 4^2", "2^3 a ¦b 4^2"], ["x ", "3^5 \nx ", "3^5 \n¦"]]);
});

test("prices on the same line don't swallow the equation", () => {
  writes([["it costs $5 and 3^5 ", "it costs $5 and $3^5$ "], ["$5 or $6, 3^5 = 243 ", "$5 or $6, $3^5 = 243$ "]]);
});

test("works the same with closing brackets turned off", () => {
  assert.equal(write("(3 + 4)^2 = 49 ", "¦", false), "$(3 + 4)^2 = 49$ ");
});

// MARK: safety

/** Picks from lists at random, the same way every time the tests run. */
const picker = (seed) => (list) => {
  seed = (seed + 0x6d2b79f5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return list[((t ^ (t >>> 14)) >>> 0) % list.length];
};

test("ordinary writing is left alone", () => {
  const prose = `I have 3 cats and 2 dogs. The meeting is 12/19 at 10:30-11:45 in room 5-101. Read pages 3-5 (about 1/2 of chapter 4).
Call +1 555-1234, or email me+2@example.com. It costs $5-$10, or 20% off. Version 2.0.1 came out in 2019/2020. He is 5'10", she's 18+.
I/O is slow 24/7; A/B tests ran 3x faster. C++ 17, B12, H2O, F-16 and COVID-19. We won 3-2! Top 10: #1, #2 and #3. 1st, 2nd, 3rd.
I <3 this. See [1] and (2). iPhone 15 Pro, USB 3.0, 4K, 3D, 5G, 100km, 8GB/s, 9am-5pm, the 1990s, 50/50, 7-11, 3 to 4 days - 2 at most.`;
  for (const line of prose.split("\n")) assert.equal(write(line + " "), line + " ");
});

test("Memo's own README has no false alarms", () => {
  for (const line of readFileSync(new URL("../../README.md", import.meta.url), "utf8").split("\n")) {
    if (/3\^5/.test(line)) continue; // describes this feature
    const words = line.split(" ");
    for (let n = 1; n <= words.length; n++) { const text = words.slice(0, n).join(" "); assert.equal(shown(text), text); }
  }
});

test("random input never breaks it, and whatever it makes is valid", () => {
  const seed = 7;
  let made = 0;
  const pick = picker(seed);
  const mathy = ["3", "10", "2.5", "x", "n", "^", "^", " + ", "+", "*", " = ", "-", "/", "(", ")", "_1", "sqrt("];
  const parts = ["3", "10", "x", "a", "n", "mc", "^", "^", "+", "-", "*", "/", "=", "<", "(", ")", "{", "}", " ", " ", "_", ".", ",", "!", "%", "$", "'", "\\", "sqrt(", "sin", "pi", "the", "`", "[", "]", "é", "😀", "|", "#", "&", "~"];
  for (let n = 0; n < 40000; n++) {
    const text = Array.from({ length: 1 + (n % 9) }, () => pick(pick([mathy, mathy, mathy, mathy, parts]))).join(""), found = findMath(text);
    if (!found) continue;
    made++;
    assert.equal(mathProblem(found.latex, false), null, `${text} → ${found.latex}`);
    assert.ok(!/[$\n]/.test(found.latex) && /\d/.test(text.slice(found.from, found.to)), text);
  }
  assert.ok(made > 300, `only ${made} conversions were tried`);
});

test("typing at random keeps the rest of the note", () => {
  const seed = 11;
  const pick = picker(seed);
  for (let n = 0; n < 400; n++) {
    const keys = Array.from({ length: 12 }, () => pick(["3", "5", "x", "^", "+", "=", " ", " ", "(", ")", "$", "`", "*", "\n", "a"]));
    const note = write(keys, "before 3^5\n¦\nafter 2^3");
    assert.ok(note.startsWith("before 3^5\n") && note.endsWith("\nafter 2^3"), keys.join(""));
  }
});

test("long lines stay fast", () => {
  for (const line of ["word ".repeat(380) + "3^5", "3 + ".repeat(450) + "3", "(".repeat(1900) + "3", "3^".repeat(900) + "3", "x = 5 ".repeat(300) + "end3"]) {
    const began = performance.now();
    findMath(line);
    const took = performance.now() - began;
    assert.ok(took < 60, `${took.toFixed(0)} ms for ${line.slice(0, 12)}…`);
  }
});
