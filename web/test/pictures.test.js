// Pictures of graphs and diagrams for other apps: which lines Memo adds, keeps, takes away, and what it draws again.
import test from "node:test";
import assert from "node:assert/strict";
import { EditorState } from "@codemirror/state";
import { ensureSyntaxTree } from "@codemirror/language";
import { memoMarkdown } from "../src/syntax.js";
import { planPictures, fingerprint, PICTURE } from "../src/pictures.js";
import { renderNote } from "../src/render.js";
import { makeIndex } from "../src/links.js";

const memory = (known = {}) => ({ known: new Map(Object.entries(known)), named: new Map(), asked: new Set(), spare: new Map() });
const state = (text) => { const s = EditorState.create({ doc: text, extensions: [memoMarkdown] }); ensureSyntaxTree(s, s.doc.length, 1000); return s; };
/** Plans, and gives the note as it would be after the plan's changes. */
function plan(text, mem = memory()) {
  const s = state(text), result = planPictures(s, mem);
  return { ...result, text: s.update({ changes: result.changes }).state.doc.toString(), mem };
}
const GRAPH = "```graph\ny = x^2\n```";
const graphHash = fingerprint("graph", "y = x^2");

test("a new graph waits for a name, then gets its line", () => {
  const mem = memory();
  let p = plan(`Intro\n${GRAPH}\nAfter`, mem);
  assert.equal(p.text, `Intro\n${GRAPH}\nAfter`, "nothing is added before the app names the picture");
  assert.deepEqual(p.renders.map((r) => [r.kind, r.name, r.hash]), [["graph", null, graphHash]]);
  // Asked once only, however often it plans.
  assert.equal(plan(`Intro\n${GRAPH}\nAfter`, mem).renders.length, 0);
  mem.named.set(graphHash, "note_graph1.png");
  mem.known.set("note_graph1.png", graphHash);
  p = plan(`Intro\n${GRAPH}\nAfter`, mem);
  assert.equal(p.text, `Intro\n${GRAPH}\n![Graph](imgs/note_graph1.png)\nAfter`);
  assert.equal(p.renders.length, 0, "the picture on file is already this one");
  assert.equal(plan(p.text, mem).changes.length, 0, "and then nothing changes");
});

test("at the end of a note the line gets a line after it, so typing can't land on it", () => {
  const mem = memory({ "note_graph1.png": graphHash });
  mem.named.set(graphHash, "note_graph1.png");
  assert.equal(plan(GRAPH, mem).text, `${GRAPH}\n![Graph](imgs/note_graph1.png)\n`);
});

test("a changed block is drawn again under the same name", () => {
  const mem = memory({ "note_graph1.png": graphHash });
  const p = plan("```graph\ny = x^3\n```\n![Graph](imgs/note_graph1.png)\n", mem);
  assert.equal(p.changes.length, 0);
  assert.deepEqual(p.renders.map((r) => [r.name, r.source]), [["note_graph1.png", "y = x^3"]]);
});

test("a line whose block is gone is taken away, and its file goes once nothing needs it", () => {
  const p = plan("Text\n![Graph](imgs/note_graph1.png)\nMore\n", memory({ "note_graph1.png": graphHash }));
  assert.equal(p.text, "Text\nMore\n");
  assert.deepEqual(p.dropped, ["note_graph1.png"]);
});

test("a block that got separated from its line takes the same name back", () => {
  const mem = memory({ "note_graph1.png": graphHash });
  const p = plan(`${GRAPH}\n\n![Graph](imgs/note_graph1.png)\n`, mem);
  assert.equal(p.text, `${GRAPH}\n![Graph](imgs/note_graph1.png)\n\n`);
  assert.deepEqual(p.dropped, []);
});

test("a graph's line isn't a diagram's, and an empty block has none", () => {
  const p = plan("```diagram\na -> b\n```\n![Graph](imgs/note_graph1.png)\n```graph\n```\n![Graph](imgs/note_graph2.png)\n");
  assert.ok(!p.text.includes("![Graph]"), p.text);
  assert.deepEqual(p.renders.map((r) => r.kind), ["diagram"]);
});

test("two blocks never share a picture: a copied block gets a name of its own", () => {
  const mem = memory({ "note_graph1.png": graphHash });
  const text = `${GRAPH}\n![Graph](imgs/note_graph1.png)\n\n${GRAPH}\n![Graph](imgs/note_graph1.png)\n`;
  let p = plan(text, mem);
  assert.equal(p.text, text, "the copy keeps the line until it has a name");
  assert.deepEqual(p.renders.map((r) => r.name), [null]);
  mem.named.set(graphHash, "note_graph2.png");
  p = plan(text, mem);
  assert.equal(p.text, `${GRAPH}\n![Graph](imgs/note_graph1.png)\n\n${GRAPH}\n![Graph](imgs/note_graph2.png)\n`);
});

test("blocks in lists keep their indentation, and other images are left alone", () => {
  const mem = memory();
  mem.named.set(fingerprint("graph", "y = 1"), "a_graph1.png");
  const p = plan("- item\n  ```graph\n  y = 1\n  ```\n![](imgs/a_img1.png)\n![Graph](imgs/photo.png)\n", mem);
  assert.equal(p.text, "- item\n  ```graph\n  y = 1\n  ```\n  ![Graph](imgs/a_graph1.png)\n![](imgs/a_img1.png)\n![Graph](imgs/photo.png)\n");
});

test("only Memo's own picture lines match", () => {
  assert.ok(PICTURE.test("![Graph](imgs/bio_week_1_graph12.png)"));
  assert.ok(PICTURE.test("  ![Diagram](imgs/ノート_diagram1.png)"));
  for (const line of ["![graph](imgs/a_graph1.png)", "![Graph](imgs/a_img1.png)", "![Graph](other/a_graph1.png)", "![Graph](imgs/a_graph1.png) more", "![Graph](imgs/a graph1.png)"]) assert.ok(!PICTURE.test(line), line);
});

test("a PDF shows the graph once, not its picture as well", () => {
  const figure = () => "<figure>graph</figure>";
  const html = renderNote(`${GRAPH}\n![Graph](imgs/note_graph1.png)\nAfter`, { folder: "", index: makeIndex([]) }, new Map(), figure);
  assert.ok(!html.includes("note_graph1"), html);
  assert.ok(html.includes("After"));
  // An image line after an ordinary code block stays.
  const plain = renderNote("```python\nx\n```\n![Graph](imgs/note_graph1.png)", { folder: "", index: makeIndex([]) }, new Map(), () => null);
  assert.ok(plain.includes("note_graph1"), plain);
});
