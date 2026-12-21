// Colored highlights: reading them, and the command that makes, recolors and removes them.
import test from "node:test";
import assert from "node:assert/strict";
import { after, editor, shown, command } from "./helpers.js";
import { readHighlight, withoutDots, opensHighlight, HIGHLIGHTS } from "../src/highlight.js";
import { counts, readTag } from "../src/syntax.js";
import { headingKey, headingText } from "../src/links.js";
import { splitDefinition } from "../src/terms.js";
import { makeIndex } from "../src/links.js";
import { renderInline, renderNote } from "../src/render.js";

const context = { folder: "", index: makeIndex(["Alpha"]) }, html = (s) => renderInline(s, context);
const set = (color, toggle) => (view) => command.highlight(view, color, toggle);

test("a dot gives the color and doesn't show; yellow needs none", () => {
  assert.equal(html("==a=="), '<mark class="md-highlight">a</mark>');
  for (const { id, dot } of HIGHLIGHTS) {
    const cls = id == "yellow" ? "md-highlight" : `md-highlight hl-${id}`;
    for (const text of [`==${dot}a b==`, `==${dot} a b==`, `==${dot}\uFE0Fa b==`]) assert.equal(html(text), `<mark class="${cls}">a b</mark>`, text);
  }
  assert.equal(html("x ==🟢**a** [Alpha]== y"), 'x <mark class="md-highlight hl-green"><strong>a</strong> <span class="md-link" data-link="Alpha">Alpha</span></mark> y');
  assert.equal(html("==a 🟢 b=="), '<mark class="md-highlight">a 🟢 b</mark>', "only at the start");
  assert.equal(html("==🍎a=="), '<mark class="md-highlight">🍎a</mark>', "other emoji are text");
  assert.match(html("==🟢=="), /🟢/, "a highlight of nothing doesn't vanish");
  assert.equal(html("🟢 a == b"), "🟢 a == b");
  assert.match(renderNote("| a |\n| --- |\n| ==🔵b== |", context), /<td><mark class="md-highlight hl-blue">b<\/mark><\/td>/);
});

test("the dot isn't counted, and isn't part of headings, tags or terms", () => {
  assert.deepEqual(counts("==🟢one two=="), counts("==one two=="));
  assert.equal(withoutDots("==🟢a== 🟢 ==b=="), "==a== 🟢 ==b==");
  assert.equal(headingKey("My ==🔴big== plan"), headingKey("My big plan"));
  assert.equal(headingText("My ==🔴big== plan"), "My big plan");
  assert.deepEqual(splitDefinition("==🟣Kernel==:: what is sent to zero").names, ["Kernel"]);
  for (const { dot } of HIGHLIGHTS) assert.equal(readTag("#math", dot.slice(-1)), "math", dot);
  assert.match(html("==🟢#math=="), /md-tag/);
});

test("the colors are offered where a highlight starts, and not elsewhere", () => {
  for (const text of ["==", "a ==", "(==", "- ==", "a == b ==", "==a== and ==", "`==` =="]) assert.equal(opensHighlight(text), true, text);
  for (const text of ["=", "===", "==a==", "a==", "5==", "==🟢a b==", "\\==", "== "]) assert.equal(opensHighlight(text), false, text);
});

test("highlighting words and selections", () => {
  assert.equal(after(set("green"), "one tw¦o three"), "one ==🟢tw¦o== three");
  assert.equal(after(set("yellow"), "one ¦two¦ three"), "one ==¦two¦== three");
  assert.equal(after(set("blue"), "one¦ two ¦three"), "one¦ ==🔵two== ¦three", "spaces at the ends stay outside");
  assert.equal(after(set("green"), "a ¦ b"), "a ==🟢¦== b");
  assert.equal(after(set("green", true), "a ¦ b", 2), "a ¦ b", "twice is back again");
  assert.equal(after(set("yellow", true), "a ¦ b", 2), "a ¦ b");
});

test("a highlight changes color, or goes away", () => {
  assert.equal(after(set("blue"), "x ==a ¦b== y"), "x ==🔵a ¦b== y");
  assert.equal(after(set("yellow"), "x ==🔵a ¦b== y"), "x ==a ¦b== y");
  assert.equal(after(set("red"), "x ==🔵 ¦a¦ b== y"), "x ==🔴¦a¦ b== y");
  assert.equal(after(set("blue"), "x ==🔵a ¦b== y"), "x ==🔵a ¦b== y", "the same again changes nothing");
  assert.equal(after(set("none"), "x ==🔵a ¦b== y"), "x a ¦b y");
  assert.equal(after(set("green", true), "x ==🔵¦a b¦== y"), "x ¦a b¦ y", "the shortcut clears it, whatever its color");
  assert.equal(after(set("none"), "plain ¦words¦"), "plain ¦words¦");
  assert.equal(after(set("none"), "a ¦ b"), "a ¦ b");
});

test("a selection over other highlights becomes one, and one over several lines marks each", () => {
  const text = (run, marked) => shown((() => { const v = editor(marked); run(v); return v; })()).replace(/¦/g, "");
  assert.equal(text(set("green"), "¦a ==b== c ==🔴d==¦ e"), "==🟢a b c d== e");
  assert.equal(text(set("green"), "a ==b ¦c== d¦ e"), "a ==🟢b c d== e");
  assert.equal(text(set("green"), "¦- one\n- [ ] two\n\n1. three¦"), "- ==🟢one==\n- [ ] ==🟢two==\n\n1. ==🟢three==");
  assert.equal(text(set("yellow", true), "¦- ==🟢one==\n- ==two==¦"), "- one\n- two");
  assert.equal(text(set("yellow", true), "¦- ==🟢one==\n- two¦"), "- ==one==\n- ==two==", "some aren't yet");
  assert.equal(text(set("green"), "¦a\n```python\nx = 1\n```\nb¦"), "==🟢a==\n```python\nx = 1\n```\n==🟢b==", "code is left alone");
  assert.equal(after(set("green"), "```python\nx¦ = 1\n```"), "not handled");
});
