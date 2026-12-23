// Notes written in Obsidian: ![[images]] and [[Note|words]].
import test from "node:test";
import assert from "node:assert/strict";
import { parser, counts } from "../src/syntax.js";
import { makeIndex, splitLabel } from "../src/links.js";
import { renderInline, renderNote, imageURL } from "../src/render.js";

const index = makeIndex(["Alpha", "Bio/Cells", "Odd|name"]);
const context = { folder: "Bio", index };
const images = (text) => [...renderInline(text, context).matchAll(/<img[^>]*>/g)].map(([tag]) => ({
  link: new URL(/src="([^"]*)"/.exec(tag)[1].replace(/&amp;/g, "&")).searchParams.get("link"), alt: /alt="([^"]*)"/.exec(tag)[1], width: /width:(\d+)px/.exec(tag)?.[1] ?? null,
}));

test("![[image]] is an image, with a caption or a width", () => {
  assert.deepEqual(images("a ![[photo.png]] b"), [{ link: "photo.png", alt: "", width: null }]);
  assert.deepEqual(images("![[Pasted image 2026.PNG|300]]"), [{ link: "Pasted image 2026.PNG", alt: "", width: "300" }]);
  assert.deepEqual(images("![[a/b.jpg|300x200]]"), [{ link: "a/b.jpg", alt: "", width: "300" }]);
  assert.deepEqual(images("![[b.svg|A cell]]"), [{ link: "b.svg", alt: "A cell", width: null }]);
  assert.deepEqual(images("![[b.svg|A cell|120]]"), [{ link: "b.svg", alt: "A cell", width: "120" }]);
  assert.deepEqual(images("![[a.png]]![[b.png]]").map((i) => i.link), ["a.png", "b.png"]);
  assert.deepEqual(images("![[100%25 real.png]]").map((i) => i.link), ["100%25 real.png"], "a name is taken as it is");
  assert.deepEqual(images("| ![[a.png\\|50]] |".slice(2, -2)), [{ link: "a.png", alt: "", width: "50" }]);
});

test("other things shown with ![[ ]] stay as text, and code stays code", () => {
  for (const text of ["![[Cells]]", "![[slides.pdf]]", "![[photo.png", "![[]]", "![[.png]]"]) assert.doesNotMatch(renderInline(text, context), /<img/, text);
  assert.doesNotMatch(renderNote("`![[a.png]]`\n```\n![[a.png]]\n```", context), /<img/);
  assert.match(renderInline("![[Cells]]", context), /!\[\[Cells\]\]/);
});

test("images written the usual way are as they were", () => {
  assert.deepEqual(images("![](imgs/a%20b.png) ![x|300](imgs/c.png)"), [{ link: "imgs/a b.png", alt: "", width: null }, { link: "imgs/c.png", alt: "x", width: "300" }]);
  assert.ok(imageURL("imgs/a.png", "Bio").startsWith("memo://files/imgs/a.png?"));
  assert.equal(imageURL("https://a.com/x.png", "Bio"), "", "never loaded from its site");
});

test("[[Note|words]] shows its words and leads to the note", () => {
  const link = (text) => /data-link="([^"]*)">([^<]*)</.exec(renderInline(text, context))?.slice(1);
  assert.deepEqual(link("[[Cells|the cell]]"), ["Cells", "the cell"]);
  assert.deepEqual(link("[[Bio/Cells#Wall|its wall]]"), ["Bio/Cells#Wall", "its wall"]);
  assert.deepEqual(link("[[Cells\\|in a table]]".replace("\\|", "|")), ["Cells", "in a table"]);
  assert.deepEqual(link("[[Odd|name]]"), ["Odd|name", "Odd|name"], "a note that is really called that");
  assert.equal(link("[[Nothing|words]]"), undefined);
  assert.equal(link("[Cells|the cell]"), undefined, "one bracket is Memo's own way, without a |");
  assert.match(renderNote("| a |\n| --- |\n| [[Cells\\|x]] |", context), /data-link="Cells">x</);
  assert.equal(splitLabel("Cells|", "Bio", index), null);
});

test("words are counted without what isn't shown", () => {
  assert.equal(counts("see ![[my photo.png|300]] [[Cells|the cell]]").words, 3);
  assert.equal(counts("see [[Cells]]").words, 2);
});

test("other brackets are read as before", () => {
  const names = (text) => { const out = []; parser.parse(text).iterate({ enter(n) { if (["Image", "NoteLink", "Link"].includes(n.name)) out.push(n.name); } }); return out; };
  assert.deepEqual(names("[Cells] [[Cells]] [a](Cells) ![a](imgs/b.png) !"), ["NoteLink", "NoteLink", "Link", "Image"]);
});
