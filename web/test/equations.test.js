// Numbers and labels of equations, and references to them.
import test from "node:test";
import assert from "node:assert/strict";
import { equationsIn, freshLabel, labelKey } from "../src/equations.js";
import { parser } from "../src/syntax.js";
import { mathProblem } from "../src/math.js";
import { makeIndex, resolveLink, headingsOf } from "../src/links.js";
import { renderNote } from "../src/render.js";
import { definitionsIn, Terms } from "../src/terms.js";

const rows = (text) => equationsIn(text).list.map((e) => e.rows.map((r) => [r.labels.join(), r.number]));
const context = { folder: "", index: makeIndex(["Other"]) };
const shown = (text, more = {}) => renderNote(text, { ...context, ...more }).replace(/<span class="katex-mathml">[^]*?<\/math><\/span>/g, "").replace(/<[^>]+>/g, "").replace(/\u200b/g, "");

test("only equations with a label are counted, in order", () => {
  assert.deepEqual(rows("$$a$$\n\n$$b \\label{one}$$\n$c \\label{no}$\n$$\nd\n\\label{two}\n$$"), [[["", null]], [["one", "(1)"]], [["two", "(2)"]]]);
  assert.deepEqual(rows("$$a \\label{}$$"), [[["", null]]]);
  assert.deepEqual(rows("$$$$\nno equations"), []);
});

test("a tag sets the number by hand, and isn't counted", () => {
  assert.deepEqual(rows("$$a \\tag{A.1} \\label{x}$$\n$$b \\tag*{$\\star$}$$\n$$c \\label{y}$$"), [[["x", "(A.1)"]], [["", "\\star"]], [["y", "(1)"]]]);
});

test("rows of align and gather have their own numbers", () => {
  const text = "$$z\\label{z}$$\n$$\n\\begin{align}\na &= b \\label{one} \\\\[2pt]\nc &= \\begin{pmatrix}1\\\\2\\end{pmatrix} \\notag \\\\\nd &= e \\\\\n\\end{align}\n$$\n$$\\begin{equation}\\begin{split}a\\\\b\\end{split}\\end{equation}$$\n$$\\begin{align*}a\\\\b\\end{align*}$$\n$$\\begin{alignat}{2}a&=b\\\\c&=d\\label{w}\\end{alignat}$$";
  assert.deepEqual(rows(text), [[["z", "(1)"]], [["one", "(2)"], ["", null], ["", "(3)"]], [["", "(4)"]], [["", null]], [["", "(5)"], ["w", "(6)"]]]);
});

test("what is drawn is always valid LaTeX, and says every number once", () => {
  const all = ["a \\label{x}", "a \\\\ b \\label{x}", "a &= b \\\\ c &= d \\label{x}", "\\begin{aligned}a&=b\\\\c&=d\\end{aligned}\\label{x}", "\n\\begin{align}\na&=b\\\\\nc&=d\n\\end{align}\n", "\\begin{gather}a\\\\b\\end{gather}", "\\begin{equation}a\\label{x}\\end{equation}", "\\begin{alignat}{2}a&=b\\\\c&=d\\end{alignat}", "\\begin{pmatrix}1\\\\2\\end{pmatrix} \\label{x}", "\\begin{cases}1\\\\2\\end{cases}"];
  for (const tex of all) for (const eq of equationsIn(`$$${tex}$$`).list) {
    for (const drawn of [eq.shown, eq.plain, ...eq.rows.map((r) => r.tex)]) assert.equal(mathProblem(drawn, true), null, `${tex} → ${drawn}`);
    assert.equal((eq.shown.match(/\\tag/g) || []).length, eq.rows.filter((r) => r.number).length, eq.shown);
    assert.ok(!/\\tag|\\label/.test(eq.plain), eq.plain);
  }
  // A label is no mistake while the equation is edited, and what comes after it is still marked in the right place.
  assert.equal(mathProblem("a \\label{x}", true), null);
  assert.equal(mathProblem("a \\label{x} \\nope", true).from, 12);
});

test("equations are found where the parser finds them", () => {
  for (const text of ["$$a$$", "a\n$$b$$\nc", "text $$a$$ text", "$$a$$ and", "- $$x$$\n1. $$y$$\n> $$z$$\n    $$w$$", "$$\na\n$$\n$$\nb", "```\n$$a$$\n```\n$$b$$", "~~~\n$$a$$\n```\n$$b$$\n~~~\n$$c$$", "$$\na $$\n$$b\nc$$\n$$d$$  ", "# $$a$$\n| $$a$$ |", "$$a$$ $$b$$", "one\n$$\n\nx\n\n$$\ntwo", "```python\n$$a$$", "$$ a\n```\n$$\nb"]) {
    const found = [];
    parser.parse(text).iterate({ enter(n) { if (n.name == "BlockMath") found.push([n.from, n.to]); } });
    assert.deepEqual(equationsIn(text).list.map((e) => [e.from, e.to]), found, JSON.stringify(text));
  }
});

test("a label can be added where a row says", () => {
  for (const text of ["$$a$$", "$$\na\n$$", "$$\n\\begin{align}\na &= b \\\\\nc &= d\n\\end{align}\n$$", "x\n\n$$ a \\\\ b $$"]) for (const [i, row] of equationsIn(text).list[0].rows.entries()) {
    const now = text.slice(0, row.at) + " \\label{new}" + text.slice(row.at), eq = equationsIn(now).list[0];
    assert.deepEqual(eq.rows[i].labels, ["new"], now);
    assert.equal(mathProblem(eq.shown, true), null, now);
  }
  assert.equal(freshLabel((n) => ["eq1", "eq2"].includes(n)), "eq3");
});

test("[#label] is a link to the equation, after headings", () => {
  const text = "# Energy\n$$a\\label{eq:Mass}$$\n$$b\\label{energy}$$", { labels } = equationsIn(text), keys = new Set(headingsOf(text).map((h) => h.text.toLowerCase()));
  const link = (t) => resolveLink(t, "", context.index, () => keys, () => ({ labels }));
  assert.equal(link("#eq:mass").row.number, "(1)");
  assert.equal(link("#Energy").kind, "heading");
  assert.equal(link("#nothing"), null);
  assert.equal(labelKey(" Eq:  Mass "), "eq: mass");
  assert.deepEqual(headingsOf("# A\n### B").map((h) => h.depth), [1, 3]);
});

test("the PDF has the numbers too, and a part of a note has none", () => {
  const text = "By [#b] and [the first](#a), not [#c].\n\n$$x\\label{a}$$\n$$y\\label{b}$$\n\n| [#b] |\n| --- |";
  assert.equal(shown(text), "By (2) and the first, not [#c].&#8203;x(1)y(2)&#8203;(2)");
  assert.equal(shown("$$x\\label{a}$$", { partial: true }), "x");
  assert.equal(shown("$$x\\tag{A}$$", { partial: true }), "x(A)");
});

test("a number changes nothing about what an equation means", () => {
  const terms = new Terms(definitionsIn("Pythagoras:: $$a^2 + b^2 = c^2 \\label{p}$$\nBoth rows::\n$$\\begin{align}a&=b\\\\c&=d\\end{align}$$").map((d) => ({ ...d, path: "N", created: 0 })), "N");
  for (const tex of ["a^2+b^2=c^2", "a^2 + b^2 = c^2 \\tag{3}", "a^2 + b^2 = c^2 \\label{other}"]) assert.ok(terms.inMath(tex).whole, tex);
  assert.ok(terms.inMath("\\begin{align*}a&=b\\tag{1}\\\\c&=d\\tag{2}\\end{align*}").whole, "rows");
});
