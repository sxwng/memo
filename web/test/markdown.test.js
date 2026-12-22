// Edge cases of the Markdown dialect, links and the PDF version of a note.
import test from "node:test";
import assert from "node:assert/strict";
import { parser, parseLine, parseTable, formatTable, counts, runnable, codeLanguage, languageMenu, dedent } from "../src/syntax.js";
import { makeIndex, resolveLink } from "../src/links.js";
import { renderInline, renderNote, imageURL, imageParts } from "../src/render.js";
import { renderMath } from "../src/math.js";

const index = makeIndex(["Alpha", "Classes/Math/Week 1", "Classes/Bio/Week 1", "Café/Menü", "a.b", "C++ (notes)"]);
const context = { folder: "", index };
const html = (s) => renderInline(s, context);
const plain = (s) => html(s).replace(/<[^>]+>/g, "").replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;/g, "'");

test("symbols that aren't formatting stay as typed", () => {
  for (const text of ["2 * 3 * 4", "a*", "**", "****", "__", "====", "a = b", "a == b", "5 == 5 == 5", "x__y", "*not closed", "**half*", "~", "$", "$ 5 $", "costs $5", "$5-$10", "a_b_c", "C:\\new", "[ ]", "[]", "][", "![", "`", "<div>", "&amp;x", "|", "a | b"]) {
    assert.equal(plain(text), text, text);
  }
});

test("formatting across punctuation, unicode and nesting", () => {
  assert.equal(html("(**a**)"), "(<strong>a</strong>)");
  assert.equal(html("**é漢字🙂**"), "<strong>é漢字🙂</strong>");
  assert.equal(html("==**a** b=="), '<mark class="md-highlight"><strong>a</strong> b</mark>');
  assert.equal(html("***a***").replace(/<\/?(em|strong)>/g, ""), "a");
  assert.equal(html("__a__ and __b__"), '<span class="md-underline">a</span> and <span class="md-underline">b</span>');
  assert.equal(html("__init__.py"), '<span class="md-underline">init</span>.py'); // __text__ always underlines; `code` keeps it literal
  assert.equal(html("\\$5 and \\[x\\]"), "$5 and [x]");
});

test("code spans keep everything literal", () => {
  assert.equal(html("`**a** $x$ [Alpha]`"), '<code class="md-code">**a** $x$ [Alpha]</code>');
  assert.equal(html("`<b>`"), '<code class="md-code">&lt;b&gt;</code>');
});

test("a note can't smuggle HTML into the page", () => {
  for (const text of ["<script>alert(1)</script>", "<img src=x onerror=alert(1)>", "[<b>](https://a.com)", "**<i>**", '![" onerror="x](imgs/a.png)', "$<script>x</script>$", "| <b>a</b> |\n| --- |\n| <script>x</script> |", "```html\n<script>x</script>\n```"]) {
    const out = renderNote(text, context);
    assert.doesNotMatch(out, /<script|<img src=x|<b>|<i>| onerror="x/, text);
  }
  assert.equal(resolveLink("javascript:alert(1)", "", index), null);
  assert.doesNotMatch(html("[x](javascript:alert(1))"), /href/);
});

test("broken LaTeX shows as an error instead of failing", () => {
  assert.match(renderMath("\\frac{1", false), /katex-error/);
  assert.match(renderMath("\\notacommand", false), /katex/);
  assert.doesNotThrow(() => renderMath("", true));
  assert.match(renderMath("a &= b \\\\ c &= d", true), /mtable/);
  assert.match(renderMath("\\begin{pmatrix}1 & 2\\\\3 & 4\\end{pmatrix}", true), /mtable/);
});

test("equations: where they may start and end", () => {
  const maths = (text) => { const out = []; parser.parse(text).iterate({ enter(n) { if (/Math$/.test(n.name)) out.push(text.slice(n.from, n.to)); } }); return out; };
  assert.deepEqual(maths("$a$ $b$"), ["$a$", "$b$"]);
  assert.deepEqual(maths("$a\nb$"), []);
  assert.deepEqual(maths("$\\$5$"), ["$\\$5$"]);
  assert.deepEqual(maths("in $$x$$ line"), ["$$x$$"]);
  assert.deepEqual(maths("- item $x$"), ["$x$"]);
  assert.deepEqual(maths("$$\n$$"), ["$$\n$$"]);
  assert.deepEqual(maths("$$\na\n$$\n$$\nb\n$$"), ["$$\na\n$$", "$$\nb\n$$"]);
  assert.deepEqual(maths("```\n$x$\n```"), []);
});

test("links: names with spaces, accents, dots and brackets", () => {
  const target = (t, folder = "") => resolveLink(t, folder, index)?.target;
  assert.equal(target("café/menü"), "Café/Menü");
  assert.equal(target("Cafe\u0301/Menu\u0308"), "Café/Menü");
  assert.equal(target("a.b"), "a.b");
  assert.equal(target("C++ (notes)"), "C++ (notes)");
  assert.equal(target("Classes/Math/Week%201"), "Classes/Math/Week 1");
  assert.equal(target("/Alpha"), "Alpha");
  assert.equal(target("Memos/Alpha.md"), "Alpha");
  assert.equal(target("math/week 1"), "Classes/Math/Week 1");
  assert.equal(target("Week 1"), undefined);
  assert.equal(target("Week 1", "Classes/Bio"), "Classes/Bio/Week 1");
  assert.equal(target("100% sure"), undefined);
  assert.equal(target("www.example.com/a?b=c"), "https://www.example.com/a?b=c");
  assert.equal(target("me@example.com"), undefined);
  assert.equal(resolveLink("~/Desktop/a.pdf", "", index).kind, "file");
  assert.equal(resolveLink("https://x.com/a b", "", index), null);
});

test("lines: nesting, odd spacing and look-alikes", () => {
  assert.equal(parseLine("  - a").level, 0);
  assert.equal(parseLine("\t\t1. a").level, 2);
  assert.equal(parseLine("- ").kind, "bullet");
  assert.equal(parseLine("-").kind, null);
  assert.equal(parseLine("1.").kind, null);
  assert.equal(parseLine("2024. A year").number, 2024);
  assert.equal(parseLine("[-]").kind, "check");
  assert.equal(parseLine("[ ] a").kind, null);
  assert.equal(parseLine("- [X] a").checked, true);
  assert.equal(parseLine("[12] a").style, "[]");
  assert.equal(parseLine("(a) b").kind, null);
  assert.equal(parseLine("####### a").kind, null);
  assert.equal(parseLine(">> a").depth, 2);
  assert.equal(parseLine("* * *").kind, null);
  assert.equal(parseLine("- - a").kind, "bullet");
  assert.equal(parseLine("").kind, null);
});

test("tables: uneven rows, alignment, code and round trips", () => {
  const uneven = renderNote("| a | b |\n| --- | --- |\n| 1 |\n| 1 | 2 | 3 |", context);
  assert.equal((uneven.match(/<td/g) || []).length, 4);
  assert.match(renderNote("| a | b |\n| :-- | --: |\n| 1 | 2 |", context), /<td style="text-align:right">2/);
  assert.match(renderNote("| a |\n| --- |\n| - x |", context), /<td>- x<\/td>/);
  assert.match(renderNote("| a |\n| --- |\n| $x$ |", context), /katex/);
  assert.match(renderNote("| a |\n| --- |\n| x \\| y |", context), /<td>x \| y<\/td>/);
  assert.doesNotMatch(renderNote("a | b\nnot a table", context), /<table/);
  const source = "| a | b |\n| --- | :---: |\n| 1 | 2 |", t = parseTable(source);
  assert.equal(formatTable(t.rows.map((r) => r.map((c) => c.text)), t.align), source);
});

test("every language is known by its usual names", () => {
  for (const [name, id] of [["python", "python"], ["py", "python"], ["Python", "python"], ["java", "java"], ["c++", "cpp"], ["cpp", "cpp"], ["js", "javascript"], ["javascript", "javascript"], ["html", "html"], ["css", "css"], ["c", "c"], ["ts", "typescript"], ["TypeScript", "typescript"], ["sql", "sql"], ["sqlite", "sql"], ["swift", "swift"], ["rb", "ruby"], ["ruby", "ruby"], ["r", "r"], ["R", "r"], ["python title=x", "python"]]) assert.equal(runnable(name)?.id, id, name);
  for (const name of ["", "json", "bash", "h", "nonsense"]) assert.equal(runnable(name), null, name);
  assert.ok(codeLanguage("json"));
  assert.equal(dedent("    a\n      b\n\nc", 4), "a\n  b\n\nc");
});

test("the language menu puts what isn't installed last", () => {
  const ids = (list) => list.map((l) => l.id);
  const all = languageMenu([]);
  assert.deepEqual(all.missing, []);
  const some = languageMenu(["r", "java", "nonsense"]);
  assert.deepEqual(ids(some.missing), ["java", "r"]);
  assert.deepEqual(ids(some.ready), ids(all.ready).filter((id) => id != "java" && id != "r"), "the others keep their order");
});

test("the PDF version of a note", () => {
  assert.equal(renderNote("", context), '<div class="md-line" style="--level:0">&#8203;</div>');
  const open = renderNote("before\n```python\nx = 1", context);
  assert.match(open, /before/); assert.match(open, /<pre>/);
  assert.match(renderNote("a\n\n\nb", context), /a<\/div>.*&#8203;.*&#8203;.*b<\/div>/);
  assert.match(renderNote("- a\n    ```python\n    x = 1\n    ```\n- b", context), /<pre><span[^>]*>x<\/span>/);
  const long = renderNote("line *a*\n".repeat(3000), context);
  assert.equal((long.match(/<em>a<\/em>/g) || []).length, 3000);
});

test("images: addresses and widths", () => {
  assert.equal(imageURL("imgs/a b.png"), "memo://files/imgs/a%20b.png");
  assert.equal(imageURL("imgs/a%20b.png"), "memo://files/imgs/a%20b.png");
  assert.equal(imageURL("https://a.com/x.png"), "https://a.com/x.png");
  assert.deepEqual(imageParts("cell|300"), { alt: "cell", width: 300 });
  assert.deepEqual(imageParts("a|b"), { alt: "a|b", width: null });
});

test("word and character counts", () => {
  const cases = [["", 0, 0], ["   \n ", 0, 4 - 0], ["don't stop", 2, 10], ["well-known", 1, 10], ["**bold** word", 2, 9], ["[-] do it", 2, 5], ["3.14 is pi", 3, 10], ["漢字", 1, 2], ["🙂", 0, 1], ["```python\nx = 1\n```", 2, 5], ["| a | b |\n| --- | --- |", 2, 9], ["![](imgs/a.png)", 0, 0], ["[Alpha](x) b", 2, 7]];
  for (const [text, words, characters] of cases) assert.deepEqual(counts(text), { words, characters }, JSON.stringify(text));
});
