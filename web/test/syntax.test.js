import test from "node:test";
import assert from "node:assert/strict";
import { parser, parseLine, parseTable, formatTable, splitRow, readFence, counts } from "../src/syntax.js";
import { makeIndex, resolveLink } from "../src/links.js";
import { renderInline, renderNote } from "../src/render.js";

const index = makeIndex(["Alpha", "Classes/Math/Week 1", "Classes/Bio/Week 1", "Classes/Bio/Cells"]);
const context = { folder: "Classes/Math", index };
const html = (s) => renderInline(s, context);
const has = (text, name) => { let hit = null; parser.parse(text).iterate({ enter(n) { if (n.name == name && !hit) hit = text.slice(n.from, n.to); } }); return hit; };

test("inline styles", () => {
  assert.equal(html("*a*"), "<em>a</em>");
  assert.equal(html("**a**"), "<strong>a</strong>");
  assert.equal(html("__a b__"), '<span class="md-underline">a b</span>');
  assert.equal(html("==a=="), '<mark class="md-highlight">a</mark>');
  assert.equal(html("~~a~~"), "<s>a</s>");
  assert.equal(html("`a*b*`"), '<code class="md-code">a*b*</code>');
  assert.equal(html("**bold *both* __under__**"), '<strong>bold <em>both</em> <span class="md-underline">under</span></strong>');
  assert.equal(html("snake__case__name a == b == c"), "snake__case__name a == b == c");
  assert.equal(html("\\*a\\*"), "*a*");
  assert.equal(html("<b>x</b>"), "&lt;b&gt;x&lt;/b&gt;");
});

test("math, but not prices", () => {
  assert.equal(has("so $x^2$ is", "InlineMath"), "$x^2$");
  assert.equal(has("costs $5 and $10 total", "InlineMath"), null);
  assert.equal(has("a\n$$\nx\n\ny\n$$\nb", "BlockMath"), "$$\nx\n\ny\n$$");
  assert.equal(has("$$x=1$$", "BlockMath"), "$$x=1$$");
  assert.equal(has("$$\nnot closed\n# h", "BlockMath"), null);
  assert.equal(has("$a*b*c$", "Emphasis"), null);
  assert.equal(has("```python\nx = '$$'\n```\n$$\ny\n$$", "BlockMath"), "$$\ny\n$$");
});

test("links go to notes, the web, or nowhere", () => {
  assert.deepEqual(resolveLink("https://a.com/x", "", index), { kind: "web", target: "https://a.com/x" });
  assert.deepEqual(resolveLink("google.com", "", index), { kind: "web", target: "https://google.com" });
  assert.deepEqual(resolveLink("Alpha.md", "Classes", index), { kind: "note", target: "Alpha" });
  assert.deepEqual(resolveLink("Week 1", "Classes/Bio", index), { kind: "note", target: "Classes/Bio/Week 1" });
  assert.deepEqual(resolveLink("../Bio/Cells", "Classes/Math", index), { kind: "note", target: "Classes/Bio/Cells" });
  assert.deepEqual(resolveLink("bio/cells", "", index), { kind: "note", target: "Classes/Bio/Cells" });
  assert.equal(resolveLink("Week 1", "", index), null);
  assert.equal(resolveLink("../../../x", "Classes", index), null);
  assert.equal(resolveLink("see below", "", index), null);
  assert.match(html("[alpha]"), /md-link/);
  assert.equal(html("an [aside **b**] here"), "an [aside <strong>b</strong>] here");
  assert.match(html("[site](https://a.com)"), /href="https:\/\/a.com">site</);
  assert.match(html("go to https://a.com/b now"), /href="https:\/\/a.com\/b"/);
  assert.equal(html("cited [1] and [x]"), "cited [1] and [x]");
});

test("line markers", () => {
  const kind = (s) => parseLine(s).kind;
  assert.deepEqual(["- a", "* a", "1. a", "1) a", "(1) a", "[1] a", "[-] a", "[x] a", "- [ ] a", "- [-] a", "# a", "> a"].map(kind),
    ["bullet", "bullet", "number", "number", "number", "number", "check", "check", "check", "check", "heading", "quote"]);
  assert.deepEqual(["*a*", "-a", "1.5 a", "[a] b", "#a", "---", "- - -", "**", "[-]a"].map(kind), Array(9).fill(null));
  assert.equal(parseLine("        - a").level, 2);
  assert.equal(parseLine("\t- a").level, 1);
  assert.equal(parseLine("[x] done").checked, true);
});

test("tables", () => {
  const source = "| a | b |\n|---|:-:|\n| 1 \\| 2 |  |";
  const t = parseTable(source);
  assert.deepEqual(t.rows.map((r) => r.map((c) => c.text)), [["a", "b"], ["1 \\| 2", ""]]);
  assert.deepEqual(t.align, ["", "center"]);
  for (const r of t.rows) for (const c of r) assert.equal(source.slice(c.from, c.to), c.text);
  assert.deepEqual(splitRow("a | b").map((c) => c.text), ["a", "b"]);
  assert.equal(formatTable([["a", "b"], ["1", "2"]], ["", "right"]), "| a | b |\n| --- | ---: |\n| 1 | 2 |");
  const out = renderNote("a | b\n--- | ---\n**1** | 2\n\nafter", context);
  assert.match(out, /<th>a<\/th>/);
  assert.match(out, /<td><strong>1<\/strong><\/td>/);
  assert.match(out, /after/);
});

test("fences", () => {
  const read = (text) => { let f; parser.parse(text).iterate({ enter(n) { if (n.name == "FencedCode") f = readFence(n.node, (a, b) => text.slice(a, b)); } }); return f; };
  assert.deepEqual([read("```python\nx\n\ny\n```").info, read("```python\nx\n\ny\n```").code], ["python", "x\n\ny"]);
  assert.equal(read("```\n```").code, "");
  assert.equal(read("```js\nopen").code, "open");
  assert.equal(read("```js\n").closed, false);
});

test("whole note", () => {
  const out = renderNote("# T\n(1) one\n(2) two\n    - in\n[-] todo\n[x] done\n\n```python\nprint('<a>')\n```\n---\nend", context, new Map([[46, "OUT"]]));
  assert.match(out, /md-h1">T</);
  assert.match(out, /\(2\)<\/span><span>two/);
  assert.match(out, /--level:1"><span class="md-marker"><span class="md-bullet">•/);
  assert.match(out, /md-box on/);
  assert.match(out, /Python/);
  assert.match(out, /&lt;a&gt;/);
  assert.match(out, /<hr>/);
  assert.match(out, />end</);
});

test("counts ignore symbols", () => {
  assert.deepEqual(counts("# Hi **there**\n- it's $5"), { words: 4, characters: 17 - 2 });
  assert.equal(counts("").words, 0);
});
