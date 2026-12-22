// Links to headings, and #tags.
import test from "node:test";
import assert from "node:assert/strict";
import { parser, readTag } from "../src/syntax.js";
import { makeIndex, resolveLink, headingsOf, headingKey, headingText } from "../src/links.js";
import { renderInline, renderNote } from "../src/render.js";

const index = makeIndex(["Alpha", "Bio/Cells", "Bio/Plan", "C", "C#", "a #1 b"]);
const context = { folder: "", index };
const go = (text, folder = "", own = []) => resolveLink(text, folder, index, () => new Set(own.map(headingKey)));

test("a link may lead to a heading in another note", () => {
  assert.deepEqual(go("Alpha#One two"), { kind: "note", target: "Alpha", heading: "One two" });
  assert.deepEqual(go("Cells.md#Wall", "Bio"), { kind: "note", target: "Bio/Cells", heading: "Wall" });
  assert.deepEqual(go("../Alpha#x", "Bio"), { kind: "note", target: "Alpha", heading: "x" });
  assert.deepEqual(go("Alpha#C# basics"), { kind: "note", target: "Alpha", heading: "C# basics" });
  assert.deepEqual(go("Alpha#My%20heading"), { kind: "note", target: "Alpha", heading: "My%20heading" });
  assert.equal(go("Nothing#One"), null);
  assert.equal(go("Alpha#"), null);
});

test("a note's name may have a # itself", () => {
  assert.deepEqual(go("a #1 b"), { kind: "note", target: "a #1 b" });
  assert.deepEqual(go("a%20%231%20b"), { kind: "note", target: "a #1 b" });
  assert.deepEqual(go("C##Intro"), { kind: "note", target: "C#", heading: "Intro" });
  assert.deepEqual(go("C#Intro"), { kind: "note", target: "C", heading: "Intro" });
  assert.equal(go("Alpha #tag"), null);
  assert.equal(go("C# basics"), null);
});

test("a link to a heading in this note has to find it", () => {
  assert.deepEqual(go("#one  TWO", "", ["One **two**"]), { kind: "heading", heading: "one  TWO" });
  assert.deepEqual(go("#One%20two", "", ["One two"]), { kind: "heading", heading: "One two" });
  assert.equal(go("#Three", "", ["One"]), null);
  assert.equal(go("#1", "", ["One"]), null);
  assert.equal(resolveLink("#One", "", index), null);
});

test("headings are read without their symbols, and not from code", () => {
  const note = "# One\ntext\n```python\n# not one\n```\n## Two ##\n#tag\n####### no\n~~~\n# no\n```\n~~~\n### [Site](https://a.com) & **bold** *it*\n#  \n``` inline ```\n# Last";
  assert.deepEqual(headingsOf(note).map((h) => headingText(h.text)), ["One", "Two", "Site & bold it", "Last"]);
  for (const h of headingsOf(note)) assert.ok(note.slice(h.from).startsWith("#"));
  assert.equal(headingKey("The  `Cell`\u0301"), headingKey("the cell\u0301"));
  assert.equal(headingText("snake_case and a * b"), "snake_case and a * b");
});

test("what is and isn't a tag", () => {
  const tags = (text) => { const out = []; parser.parse(text).iterate({ enter(n) { if (n.name == "Tag") out.push(text.slice(n.from, n.to)); } }); return out; };
  assert.deepEqual(tags("#bio and #math/calculus-2, (#MATH1010) **#b_c** #é漢字."), ["#bio", "#math/calculus-2", "#MATH1010", "#b_c", "#é漢字"]);
  assert.deepEqual(tags("- #a\n> #b\n[-] #c\n## H #d\n#e"), ["#a", "#b", "#c", "#d", "#e"]);
  assert.deepEqual(tags("# no\n#1 #12 C# a#b \\#c `#d` $#e$ ## # #- &#x41; https://a.com/#f [t](https://a.com/#g)"), []);
  assert.deepEqual(tags("```python\n#no\n```\n$$\n#no\n$$"), []);
  assert.deepEqual(tags("#a/ #b- #c// #d/e/ [#f] #g's"), ["#a", "#b", "#c", "#d/e", "#f", "#g"]);
  assert.equal(readTag("#a", "x"), null);
});

test("links to headings and tags in the PDF and in tables", () => {
  const plain = (s) => s.replace(/<[^>]+>/g, "");
  assert.equal(plain(renderInline("[Alpha#One]", context)), "Alpha › One");
  assert.equal(plain(renderNote("# One\n[#One] [#Two] [go](#one)", context)), "OneOne [#Two] go");
  assert.match(renderNote("# One\n| a |\n| --- |\n| [#One] #x |", context), /data-link="#One">One<.*md-tag">#x</);
  assert.match(renderInline("[see](Alpha)", context), /data-link="Alpha">see</);
  assert.doesNotMatch(renderInline('[Alpha#"><img>]', context), /<img/);
});
