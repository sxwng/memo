// What the version history marks as changed.
import test from "node:test";
import assert from "node:assert/strict";
import { JSDOM } from "jsdom";
import { diff, compareInline, compareNotes } from "../src/compare.js";
import { renderNote } from "../src/render.js";
import { makeIndex } from "../src/links.js";

const context = { folder: "", index: makeIndex(["Alpha"]) };
const compare = (before, after) => compareNotes(after, before, context, () => null);
const page = (before, after) => new JSDOM(compare(before, after).html).window.document.body;
const marks = (before, after) => {
  const body = page(before, after), all = (s) => [...body.querySelectorAll(s)].map((e) => e.textContent.replace(/\u200b/g, ""));
  return { ins: all("ins"), del: all("del"), added: all(".v-added"), removed: all(".v-removed"), changed: body.querySelectorAll(".v-changed").length };
};
const none = { ins: [], del: [], added: [], removed: [], changed: 0 };

function check(a, b) {
  const steps = diff(a, b), was = [], is = [];
  for (const [kind, i, j] of steps) { if (kind != "+") was.push(a[i]); if (kind != "-") is.push(b[j]); if (kind == "=") assert.equal(a[i], b[j]); }
  assert.deepEqual(was, a); assert.deepEqual(is, b);
  return steps.filter(([kind]) => kind == "=").length;
}

test("diff: leads from one to the other, keeping as much as possible", () => {
  assert.equal(check([], []), 0);
  assert.equal(check(["a"], []), 0);
  assert.equal(check([], ["a"]), 0);
  assert.equal(check([..."abcabba"], [..."cbabac"]), 4);
  let seed = 7;
  const random = (n) => (seed = (seed * 48271) % 2147483647) % n;
  for (let k = 0; k < 300; k++) check(Array.from({ length: random(12) }, () => random(4)), Array.from({ length: random(12) }, () => random(4)));
});

test("diff: very long notes", () => {
  const a = Array.from({ length: 6000 }, (_, i) => "line " + i), b = a.flatMap((l, i) => (i % 3 == 0 ? ["new " + i, l] : i % 7 == 0 ? [] : [l]));
  const began = Date.now();
  assert.equal(check(a, b), b.filter((l) => l.startsWith("line")).length);
  check(a, a.map((l) => l + "!"));
  check(Array(5000).fill("x"), Array(5000).fill("y"));
  assert.ok(Date.now() - began < 3000, `${Date.now() - began} ms`);
});

test("words: only what changed is marked", () => {
  assert.equal(compareInline("the cat sat", "the dog sat"), "the <del>cat</del><ins>dog</ins> sat");
  assert.equal(compareInline("one two three", "one four five three"), "one <del>two</del><ins>four five</ins> three");
  assert.equal(compareInline("a b c d", "a x y d"), "a <del>b c</del><ins>x y</ins> d");
  assert.equal(compareInline("same", "same"), "same");
  assert.equal(compareInline("start end", "end"), "<del>start </del>end");
  assert.equal(compareInline("end", "end!"), "end<ins>!</ins>");
  assert.equal(compareInline("a &amp; b", "a &lt; b"), "a <del>&amp;</del><ins>&lt;</ins> b");
});

test("words: marks stay inside formatting, and an equation counts as one word", () => {
  assert.equal(compareInline("a <strong>b</strong> c", "a <strong>x</strong> c"), "a <del>b</del><strong><ins>x</ins></strong> c");
  assert.equal(compareInline("a b", "a <strong>b</strong>"), "a <strong>b</strong>");
  const m = marks("so $x^2$ holds here", "so $x^3$ holds here"), body = page("so $x^2$ holds here", "so $x^3$ holds here");
  assert.equal(m.ins.length, 1); assert.equal(m.del.length, 1);
  assert.ok(body.querySelector("ins > .katex") && body.querySelector("del > .katex"));
  assert.ok(page("see ![a](imgs/a.png) now", "see ![a](imgs/b.png) now").querySelector("ins > img") );
});

test("notes: the same text has no marks and looks like the note", () => {
  const text = "# T\n\n- a\n  1. b\n[-] c\n> q\n\n| a |\n| --- |\n| 1 |\n\n```python\nprint(1)\n```\n\n$$\nx\n$$\n---\nend [Alpha]\n";
  assert.deepEqual(compare(text, text), { html: renderNote(text, context), changes: 0 });
  assert.equal(compareNotes(text, null, context, () => null).html, renderNote(text, context));
});

test("notes: lines added, removed and edited", () => {
  assert.deepEqual(marks("a\nb", "a\nnew line\nb"), { ...none, added: ["new line"] });
  assert.deepEqual(marks("a\nold line\nb", "a\nb"), { ...none, removed: ["old line"] });
  assert.deepEqual(marks("the quick brown fox", "the quick red fox"), { ...none, ins: ["red"], del: ["brown"], changed: 1 });
  assert.deepEqual(marks("apples and pears", "quantum field theory"), { ...none, added: ["quantum field theory"], removed: ["apples and pears"] }, "nothing in common");
  assert.deepEqual(marks("", "first words"), { ...none, added: ["first words"] });
  assert.deepEqual(marks("a\n\n\nb", "a\nb"), none, "empty lines are only space");
  assert.equal(compare("a\nb", "a\nc\nb").changes, 1);
});

test("notes: a changed line is found among new ones", () => {
  assert.deepEqual(marks("intro\nthe cell is small\nend", "intro\nsomething else entirely\nthe cell is very small\nend"), { ...none, added: ["something else entirely"], ins: ["very "], changed: 1 });
});

test("notes: a line that only changed its kind is marked", () => {
  for (const [a, b] of [["[-] do it", "[x] do it"], ["title here", "# title here"], ["- a thing", "1. a thing"], ["a *word*", "a **word**"]]) assert.deepEqual(marks(a, b), { ...none, changed: 1 }, b);
});

test("notes: code is compared by line, and tables by cell", () => {
  const code = page("```python\na = 1\nb = 2\nprint(a)\n```", "```python\na = 1\nb = 3\nprint(a)\n```"), lines = (s) => [...code.querySelectorAll(s)].map((e) => e.textContent);
  assert.deepEqual([lines(".add"), lines(".cut")], [["b = 3"], ["b = 2"]]);
  assert.equal(code.querySelectorAll(".v-code").length, 4);
  const table = (x) => `| a | b |\n| --- | --- |\n| 1 | ${x} |`;
  assert.deepEqual(marks(table("2"), table("5")), { ...none, ins: ["5"], del: ["2"], changed: 1 });
  const grown = marks(table("2"), table("2") + "\n| 3 | 4 |");
  assert.equal(grown.added.length + grown.removed.length, 2, "another row: the old table and the new one");
  const empty = marks(table(""), table("now"));
  assert.deepEqual([empty.ins, empty.del], [["now"], []]);
});

test("notes: equations, graphs and dividers are shown whole", () => {
  assert.equal(page("$$\nx\n$$", "$$\ny\n$$").querySelectorAll(".v-added .katex, .v-removed .katex").length > 1, true);
  const figures = (fence, code) => (fence.info == "graph" ? `<b>${code}</b>` : null);
  const { html } = compareNotes("```graph\ny = 2\n```", "```graph\ny = 1\n```", context, figures);
  assert.match(html, /v-removed"><b>y = 1[^]*v-added"><b>y = 2/);
  assert.deepEqual(marks("a\nb", "a\n---\nb").added, [""]);
});

test("a version can't smuggle HTML into the page", () => {
  const bad = "<img src=x onerror=alert(1)> <script>alert(1)</script>";
  for (const [a, b] of [[bad, "safe"], ["safe", bad], [bad + " one", bad + " two"], ["| " + bad + " |\n| --- |\n| 1 |", "| " + bad + " |\n| --- |\n| 2 |"], ["```\n" + bad + "\n```", "```\n" + bad + " x\n```"], ["$a$", "$<script>x</script>$"]]) {
    const body = page(a, b);
    assert.equal(body.querySelectorAll("script, img").length, 0, b);
  }
});
