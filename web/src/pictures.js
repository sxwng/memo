// Pictures of graphs and diagrams, for other apps and devices. Under each graph or diagram block Memo keeps a line
// like ![Graph](imgs/bio_week_1_graph1.png); Memo hides it, and other apps show the picture. The picture is
// redrawn when the block changes. These lines are added and removed outside the undo history.
import { ViewPlugin } from "@codemirror/view";
import { Transaction } from "@codemirror/state";
import { ensureSyntaxTree, syntaxTree } from "@codemirror/language";
import { readEmbed } from "./embed.js";
import { send } from "./bridge.js";
import { PICTURE } from "./syntax.js";
export { PICTURE };

const KINDS = { graph: "Graph", diagram: "Diagram" };
/** Changes when pictures are drawn differently, so they are all drawn again. */
const STYLE = "1";

/** A short fingerprint of a block's kind and text. */
export function fingerprint(kind, source) {
  let h = 0x811c9dc5;
  const text = STYLE + kind + "\n" + source;
  for (let i = 0; i < text.length; i++) { h ^= text.charCodeAt(i); h = Math.imul(h, 0x01000193); }
  return (h >>> 0).toString(16).padStart(8, "0");
}

/** The picture line right after a graph or diagram block, if it has one: {from, to, name}. */
export function pictureAfter(doc, node, kind) {
  const last = doc.lineAt(node.to);
  if (last.number >= doc.lines) return null;
  const next = doc.line(last.number + 1), m = PICTURE.exec(next.text);
  return m && m[1] == KINDS[kind] ? { from: next.from, to: next.to, name: m[2] } : null;
}

/** The graph and diagram blocks of a note: [{node, kind, source}]. */
function embedsIn(state) {
  const tree = ensureSyntaxTree(state, state.doc.length, 200) || syntaxTree(state), out = [];
  tree.iterate({
    enter(ref) {
      if (ref.name == "FencedCode") {
        const embed = readEmbed(ref.node, state);
        if (embed?.closed) out.push({ node: ref.node, kind: embed.kind, source: embed.source });
        return false;
      }
      if (ref.name == "Paragraph" || ref.name.startsWith("ATXHeading")) return false;
    },
  });
  return out;
}

/**
 * What to do so that every graph and diagram has its picture: `changes` for the note, `renders` to draw and send
 * ({kind, source, hash, name}; name is null for a new picture, which the app names), and `dropped`, names no longer used.
 * `memory` is {known: name → fingerprint of what the file shows, named: fingerprint → name the app gave, asked: Set of
 * fingerprints waiting for a name, spare: names taken off this note that a block may take again}.
 */
export function planPictures(state, memory) {
  const { doc } = state, { known, named, asked, spare } = memory;
  const changes = [], renders = [], kept = new Set(), used = new Set(), lacking = [];
  // Blocks with their own picture line.
  for (const block of embedsIn(state)) {
    const { node, kind, source } = block;
    if (!source.trim()) continue;
    const picture = pictureAfter(doc, node, kind), hash = fingerprint(kind, source);
    if (picture && !used.has(picture.name)) {
      used.add(picture.name);
      kept.add(picture.from);
      // At the very end of a note, typing would go onto the hidden line: it gets a line after it.
      if (picture.to == doc.length) changes.push({ from: picture.to, insert: "\n" });
      if (known.get(picture.name) != hash) renders.push({ kind, source, hash, name: picture.name });
    } else {
      if (picture) kept.add(picture.from); // a copy of another block's line: it gets its own name below, or stays for now
      lacking.push({ ...block, picture, hash });
    }
  }
  // Picture lines that no longer follow their block, or follow one that is empty: their names can be taken again.
  for (let n = 1; n <= doc.lines; n++) {
    const line = doc.line(n);
    if (!line.text.includes("![")) continue;
    const m = PICTURE.exec(line.text);
    if (!m || kept.has(line.from)) continue;
    // With its line break: the one after it where there is one, so nothing added after the line before it is touched.
    changes.push(n < doc.lines || n == 1 ? { from: line.from, to: Math.min(doc.length, line.to + 1) } : { from: line.from - 1, to: line.to });
    if (!used.has(m[2])) {
      const kind = m[1].toLowerCase();
      if (!spare.has(kind)) spare.set(kind, []);
      if (!spare.get(kind).includes(m[2])) spare.get(kind).push(m[2]);
    }
  }
  // Blocks without a line: a name the app gave for this text, one taken off the note just now, or a new one.
  let waiting = false;
  for (const { node, kind, source, picture, hash } of lacking) {
    const first = doc.lineAt(node.from), last = doc.lineAt(node.to), indent = " ".repeat(node.from - first.from), list = spare.get(kind) || [];
    let name = named.get(hash);
    if (name && used.has(name)) name = null;
    if (!name && list.length) {
      name = list.shift();
      renders.push({ kind, source, hash, name });
    }
    if (!name) {
      waiting = true;
      if (!asked.has(hash)) { asked.add(hash); renders.push({ kind, source, hash, name: null }); }
      continue;
    }
    named.delete(hash);
    used.add(name);
    const line = `${indent}![${KINDS[kind]}](imgs/${name})`;
    if (picture) changes.push({ from: picture.from, to: picture.to, insert: line });
    else changes.push({ from: last.to, insert: "\n" + line + (last.number == doc.lines ? "\n" : "") });
  }
  // Names nothing will take back: once no block waits for one, their files can go.
  const dropped = [];
  if (!waiting) {
    for (const [kind, list] of spare) { dropped.push(...list.filter((n) => !used.has(n))); spare.set(kind, []); }
    for (const [hash, name] of named) { if (!used.has(name)) dropped.push(name); named.delete(hash); }
  }
  return { changes, renders, dropped };
}

// MARK: drawing

let drawers = null;
/** How pictures are drawn: {graph(source) → canvas, diagram(source) → Promise of canvas}. Set by editor.js. */
export function setDrawers(d) { drawers = d; }

async function draw(kind, source) {
  const canvas = await drawers[kind](source);
  return canvas ? canvas.toDataURL("image/png").replace(/^data:image\/png;base64,/, "") : null;
}

// MARK: keeping them up to date

let on = false;
let memory = { known: new Map(), named: new Map(), asked: new Set(), spare: new Map() };
let current = null;

/** A note was opened: `known` is what the app has on file, {name: fingerprint}. */
export function resetPictures(known = {}) {
  memory = { known: new Map(Object.entries(known)), named: new Map(), asked: new Set(), spare: new Map() };
}
/** Settings → Storage. */
export function setPicturesOn(value) {
  const was = on;
  on = !!value;
  if (on && !was) current?.soon(50);
}
/** The app filed a new picture. */
export function pictureSaved(hash, name) {
  memory.asked.delete(hash);
  memory.named.set(hash, name);
  memory.known.set(name, hash);
  current?.soon(0);
}

const own = Transaction.userEvent.of("memo.pictures");
export const pictures = ViewPlugin.fromClass(class {
  constructor(view) { this.view = view; this.timer = null; this.busy = Promise.resolve(); current = this; this.soon(400); }
  update(u) { if (u.docChanged && !u.transactions.some((t) => t.isUserEvent("memo.pictures"))) this.soon(900); }
  soon(ms) { clearTimeout(this.timer); this.timer = setTimeout(() => this.run(), ms); }
  run() {
    if (!on || !drawers || !this.view.dom.isConnected) return;
    const plan = planPictures(this.view.state, memory);
    if (plan.changes.length) {
      this.view.dispatch({ changes: plan.changes, annotations: [Transaction.addToHistory.of(false), own] });
    }
    for (const name of plan.dropped) { memory.known.delete(name); send("dropPicture", { name }); }
    // One at a time, so a note full of graphs doesn't hold up typing.
    for (const job of plan.renders) {
      if (job.name) memory.known.set(job.name, job.hash);
      this.busy = this.busy.then(async () => {
        try {
          const data = await draw(job.kind, job.source);
          if (data) send("picture", { kind: job.kind, hash: job.hash, name: job.name, data });
          else if (!job.name) memory.asked.delete(job.hash);
        } catch (e) { send("problem", { text: "picture: " + e.message }); if (!job.name) memory.asked.delete(job.hash); }
        await new Promise((r) => setTimeout(r, 0));
      });
    }
  }
  destroy() { clearTimeout(this.timer); if (current == this) current = null; }
});
