import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { EditorState } from "@codemirror/state";
import { ensureSyntaxTree } from "@codemirror/language";
import { memoMarkdown, counts } from "../src/syntax.js";
import { renderNote } from "../src/render.js";
import { makeIndex } from "../src/links.js";
import { sourceIn, siteOf, imageSaved, imageRefreshed } from "../src/webimages.js";

const context = { folder: "", path: "N", index: makeIndex([]) };
const html = (text, live) => renderNote(text, { ...context, live });
function saved(text, answer, act = imageSaved) {
  const view = { state: EditorState.create({ doc: text, extensions: [memoMarkdown] }), dispatch(spec) { this.state = this.state.update(spec).state; ensureSyntaxTree(this.state, this.state.doc.length, 1000); } };
  return [act(view, answer), view.state.doc.toString()];
}

test("an image on a website is never loaded, however it is written", () => {
  for (const image of ["![a](https://a.com/x.png)", "![a](HTTP://a.com/x.png)", "![a](<https://a.com/x y.png>)", "![[https://a.com/x.png]]", "![a](https:a.com/x.png)", "| ![a](https://a.com/x.png) |\n| --- |\n| b |", "- **![a](https://a.com/x.png \"t\")**", "T:: ![a](https://a.com/x.png)"]) {
    for (const live of [true, false]) {
      const out = html(image, live);
      assert.ok(!/<img/.test(out) && out.includes("Image from a.com"), `${image} → ${out}`);
      assert.equal(out.includes("data-save"), live, "it can be saved only in the editor");
    }
  }
  assert.ok(!html('![a](https://a.com/"onload="x)', true).includes('"onload="x'), "an address can't add anything to the page");
});

test("a saved image has its site above it in the editor, and nothing in a PDF", () => {
  const image = '![a|300](imgs/a.png "https://a.com/x.png")';
  assert.ok(html(image, true).includes("a.com · <button") && html(image, true).includes("data-refresh=\"imgs/a.png\""));
  assert.ok(!html(image, false).includes("a.com") && html(image, false).includes("<img"));
  assert.ok(!html('![a](imgs/a.png "A title")', true).includes("Refresh"), "an ordinary title is only a title");
  assert.equal(sourceIn("My chart https://a.com/x.png"), "https://a.com/x.png");
  assert.equal(sourceIn("see https://a.com for more"), null);
  assert.equal(siteOf("https://google.com@evil.org/a"), "evil.org");
  assert.equal(siteOf("https://" + "a".repeat(50) + ".evil.org/").slice(-9), ".evil.org");
});

test("saving puts the copy in the note and keeps the address, words and width", () => {
  const url = "https://a.com/x.png", answer = { url, address: "imgs/n_img1.png", source: url }, to = 'imgs/n_img1.png "https://a.com/x.png"';
  for (const [before, after] of [
    ["![](https://a.com/x.png)", `![](${to})`],
    ["a ![b|300](https://a.com/x.png) c ![](https://a.com/x.png) ![](https://a.com/y.png)", `a ![b|300](${to}) c ![](${to}) ![](https://a.com/y.png)`],
    ["![](<https://a.com/x.png>)", `![](${to})`],
    ["![](https://a.com/x.png 'My \"best\" chart')", `![](imgs/n_img1.png "My 'best' chart https://a.com/x.png")`],
    ["![[https://a.com/x.png]]", `![](${to})`], ["![[https://a.com/x.png|300]]", `![|300](${to})`], ["![[https://a.com/x.png|cat|300]]", `![cat|300](${to})`],
    ["| a |\n| --- |\n| ![b\\|300](https://a.com/x.png) |", `| a |\n| --- |\n| ![b\\|300](${to}) |`],
  ]) assert.deepEqual(saved(before, answer), [true, after]);
  assert.deepEqual(saved("```\n![](https://a.com/x.png)\n```", answer), [false, "```\n![](https://a.com/x.png)\n```"], "code is left alone");
  assert.deepEqual(saved("gone", answer), [false, "gone"]);
});

test("an address with brackets, quotes or a | can't end the title, the image or a table's cell", () => {
  const url = 'https://a.com/x_(1).png?a=[b]|"c"';
  const [placed, text] = saved("![](<" + url + ">)", { url, address: "imgs/a.png", source: url });
  assert.ok(placed);
  assert.equal(text, '![](imgs/a.png "https://a.com/x_%281%29.png?a=%5Bb%5D%7C%22c%22")');
  assert.ok(html("| " + text + " |\n| --- |\n| b |", true).includes("a.com · "));
  assert.equal(counts("one " + text + " two").words, 2);
  // In a table a | is written \|, and the app is asked for the real one.
  assert.ok(html("| ![](https://a.com/x?a\\|b) |\n| --- |\n| b |", true).includes('data-save="https://a.com/x?a|b"'));
  assert.ok(saved("| ![](https://a.com/x?a\\|b) |\n| --- |\n| b |", { url: "https://a.com/x?a|b", address: "imgs/a.png", source: "https://a.com/x?a|b" })[0]);
});

test("refreshing into another type of image leads to the new file", () => {
  const text = '![b|300](imgs/a.png "Chart https://a.com/x")';
  assert.deepEqual(saved(text, { src: "imgs/a.png", url: "https://a.com/x", address: "imgs/n_img2.jpg" }, imageRefreshed), [true, '![b|300](imgs/n_img2.jpg "Chart https://a.com/x")']);
  assert.deepEqual(saved(text, { src: "imgs/a.png", url: "https://a.com/x" }, imageRefreshed), [false, text], "of the same type, the note stays as it is");
});

test("people read about Memo's image storage, and its folder's name only once, where the Welcome note explains it", () => {
  const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
  assert.equal(read("../src/welcome.md").split("imgs").length, 2);
  assert.match(read("../src/welcome.md"), /stored in `\/imgs`, Memo's centralized image storage/);
  // Texts in the app's own code: a word in quotes beside others, not a path or a name by itself.
  const texts = (source) => source.split("\n").filter((line) => !/^\s*(\/\/|\*|\/\*)/.test(line) && /["`>][^"`]*\s(in|to|outside|called)\s+“?imgs\b/i.test(line));
  for (const file of ["SettingsView", "Sidebar", "Workspace", "Library", "ImageOffer", "Setup", "ClaudeSettings", "WebImages"]) assert.deepEqual(texts(read(`../../Sources/Memo/${file}.swift`)), [], file);
  assert.deepEqual(texts(read("../src/webimages.js")), []);
});
