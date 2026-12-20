// How diagrams are written in a note, and where their shapes and lines go.
import test from "node:test";
import assert from "node:assert/strict";
import { counts, embedded, runnable, codeLanguage } from "../src/syntax.js";
import { renderNote } from "../src/render.js";
import { makeIndex } from "../src/links.js";
import { parseDiagram, writeDiagram, placeNodes, edgeLines, borderPoint, sizeOf, wrapText, newID, bounds, drawDiagram, boxOf, diagramHTML } from "../src/diagram-model.js";

test("nodes and connections are read", () => {
  const d = parseDiagram("a: Open it @ 40,40 {round, green}\nb: Signed in? @ 240,-10.5 160x90 {diamond}\na -> b: first {dashed, red}\nb -- a\nheight: 420");
  assert.deepEqual(d.nodes[0], { id: "a", text: "Open it", x: 40, y: 40, w: null, h: null, shape: "round", color: "green" });
  assert.deepEqual(d.nodes[1], { id: "b", text: "Signed in?", x: 240, y: -10.5, w: 160, h: 90, shape: "diamond", color: "gray" });
  assert.deepEqual(d.edges, [{ from: "a", to: "b", arrow: "->", text: "first", dashed: true, color: "red" }, { from: "b", to: "a", arrow: "--", text: "", dashed: false, color: "gray" }]);
  assert.equal(d.height, 420);
});

test("short forms work: only connections, no places, other arrows", () => {
  const d = parseDiagram("start->end\nend <- middle\nx <-> y: both\np --> q\nÉté: Summer");
  assert.deepEqual(d.nodes.map((n) => n.id), ["start", "end", "middle", "x", "y", "p", "q", "Été"]);
  assert.deepEqual(d.edges.map((e) => [e.from, e.arrow, e.to, e.dashed]), [["start", "->", "end", false], ["middle", "->", "end", false], ["x", "<->", "y", false], ["p", "->", "q", true]]);
  assert.equal(d.nodes[0].text, "start");
});

test("any text survives being written and read", () => {
  for (const text of ["", "plain", "two\nlines", "a \\ b", "back\\nslash", "curly {blue}", "{}", "at @ 1,2", "at @ 1,2 30x40", "a: b", "a -> b", "x {", "\"quotes\" <b>&", "é 🙂", "- [ ] item", "``` fence", "// slashes", "height: 3"]) {
    const model = { nodes: [{ id: "a", text, x: 1, y: 2, w: null, h: null, shape: "box", color: "gray" }, { id: "b", text, x: -5, y: 0, w: 50, h: 60, shape: "oval", color: "red" }], edges: [{ from: "a", to: "b", arrow: "<->", text, dashed: false, color: "gray" }, { from: "b", to: "b", arrow: "--", text, dashed: true, color: "blue" }], extra: ["// kept"], height: null };
    const source = writeDiagram(model);
    assert.equal(source.split("\n").length, 5, "one line each");
    assert.deepEqual(parseDiagram(source), model, JSON.stringify(text));
  }
});

test("lines that aren't understood are kept", () => {
  const source = "??? what\n// note\na: A @ 0,0";
  assert.equal(writeDiagram(parseDiagram(source)), source);
});

test("nodes without a place get one, along the arrows and apart", () => {
  const d = parseDiagram("a -> b\nb -> c\na -> d\nc -> a\nz: alone @ 0,0");
  assert.equal(placeNodes(d), true);
  const at = Object.fromEntries(d.nodes.map((n) => [n.id, n]));
  assert.ok(at.a.x < at.b.x && at.b.x < at.c.x && at.d.x == at.b.x && at.d.y != at.b.y);
  for (const n of d.nodes) for (const m of d.nodes) if (n != m) { const p = boxOf(n), q = boxOf(m); assert.ok(p.x + p.w <= q.x || q.x + q.w <= p.x || p.y + p.h <= q.y || q.y + q.h <= p.y, `${n.id} and ${m.id} overlap`); }
  assert.equal(at.z.x, 0);
  assert.equal(placeNodes(d), false);
  const big = parseDiagram(Array.from({ length: 60 }, (_, i) => `n${i} -> n${(i * 7 + 1) % 60}`).join("\n")), began = performance.now();
  placeNodes(big);
  assert.ok(performance.now() - began < 1500 && big.nodes.every((n) => Number.isFinite(n.x)));
});

test("lines end on the edge of each shape", () => {
  const box = { x: 0, y: 0, w: 100, h: 50 };
  assert.deepEqual(borderPoint("box", box, { x: 500, y: 25 }), { x: 100, y: 25 });
  assert.deepEqual(borderPoint("box", box, { x: 50, y: -100 }), { x: 50, y: 0 });
  assert.deepEqual(borderPoint("oval", box, { x: 500, y: 25 }), { x: 100, y: 25 });
  const d = borderPoint("diamond", box, { x: 150, y: 75 });
  assert.ok(Math.abs(Math.abs(d.x - 50) / 50 + Math.abs(d.y - 25) / 25 - 1) < 1e-9);
  assert.ok(Number.isFinite(borderPoint("box", box, { x: 50, y: 25 }).x), "one on top of the other");
});

test("several connections between the same nodes bend apart, and one can loop", () => {
  const lines = (s) => { const d = parseDiagram("a: A @ 0,0\nb: B @ 300,0\n" + s); return edgeLines(d); };
  assert.ok(lines("a -> b")[0].d.includes("L"), "one alone is straight");
  const [p, q] = lines("a -> b\nb -> a");
  assert.ok(Math.abs(p.middle.y - q.middle.y) > 20, "opposite arrows don't cover each other");
  assert.equal(new Set(lines("a -> b\na -> b\na -> b").map((l) => Math.round(l.middle.y))).size, 3);
  const [loop] = lines("a -> a");
  assert.ok(loop.d.includes("C") && loop.middle.y < 0);
});

test("text wraps, and shapes grow around it", () => {
  assert.deepEqual(wrapText("one two three", 60), ["one two", "three"]);
  assert.deepEqual(wrapText("a\n\nb", 60), ["a", "", "b"]);
  assert.equal(wrapText("x".repeat(50), 74).join(""), "x".repeat(50));
  assert.deepEqual(wrapText("", 60), [""]);
  const size = (text, shape = "box") => sizeOf({ text, shape });
  assert.ok(size("a much longer piece of text than the other, over lines").h > size("a").h);
  assert.ok(size("word", "diamond").w > size("word").w);
  assert.deepEqual(sizeOf({ text: "long ".repeat(50), shape: "box", w: 80, h: 40 }), { w: 80, h: 40 });
});

test("new names are free, and drawing escapes text", () => {
  assert.equal(newID(parseDiagram("n2: x\nn3: y")), "n4");
  assert.equal(newID(parseDiagram("")), "n1");
  const svg = drawDiagram(parseDiagram("a: <script>x</script> @ 0,0\na -> a: <b> & \"c\""));
  assert.ok(!svg.includes("<script>") && !svg.includes("<b>") && svg.includes("&lt;script&gt;"));
  assert.equal(diagramHTML(""), "");
  assert.ok(diagramHTML("a -> b").includes("<svg"));
  const b = bounds(parseDiagram("a: A @ 10,20 100x50\nb: B @ 300,200 100x50"));
  assert.deepEqual(b, { x: 10, y: 20, w: 390, h: 230 });
});

test("graphs and diagrams are pictures: not counted as words, not code to run", () => {
  assert.equal(counts("one\n```graph\ny = x\n```\ntwo\n```diagram\na -> b: text\n```\nthree\n```graph\n```\nfour").words, 4);
  assert.equal(counts("```python\nx = 1\n```\n```graph\nnever closed").words, 4);
  assert.equal(embedded("graph").id, "graph");
  assert.equal(embedded("Diagram {x}").id, "diagram");
  assert.equal(embedded("python"), null);
  assert.equal(runnable("graph"), null);
  assert.equal(runnable("terminal").id, "terminal");
  for (const name of ["bash", "sh", "zsh", "shell"]) assert.ok(!runnable(name) && codeLanguage(name), `${name} is shown, not run: it may be only an example`);
});

test("the PDF uses the picture in place of the text", () => {
  const html = renderNote("a\n```graph\ny = x\n```\n```js\n1\n```", { folder: "", index: makeIndex([]) }, new Map(), (fence, code) => (fence.info == "graph" ? `<b>${code}</b>` : null));
  assert.ok(html.includes("<b>y = x</b>") && !html.includes("Graph") && html.includes("JavaScript"));
});
