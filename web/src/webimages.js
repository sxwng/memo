// Images from websites. Showing one from its site would tell that site who opened the note and when, so Memo never does by
// itself: it keeps a copy in imgs and shows that. One the person writes or pastes is copied right away. One that came with a
// note shows as a box with a button. A copy keeps its address in the image's title, ![](imgs/a.png "https://…"), so that it
// can be refreshed. The app does the downloading: see WebImages.swift.
import { ViewPlugin } from "@codemirror/view";
import { syntaxTree, ensureSyntaxTree } from "@codemirror/language";
import { isolateHistory } from "@codemirror/commands";
import { readImage } from "./render.js";
import { redraw } from "./context.js";
import { escapeHTML } from "./text.js";
import { send } from "./bridge.js";

export const isWeb = (src) => /^https?:/i.test(src);
/** A web image's address as the app gets it: a | in a table is written \|. */
const plain = (src) => src.replace(/\\\|/g, "|");
/** The address at the end of a saved image's title, or null. */
export const sourceIn = (title) => /(?:^|\s)(https?:\/\/\S+)$/i.exec(title)?.[1] ?? null;
/** The site's name. Of a long one the end stays, which says whose it is. */
export function siteOf(address) {
  let name = address;
  try { name = new URL(address).hostname || address; } catch { /* as typed */ }
  return name.length > 40 ? "…" + name.slice(-39) : name;
}
/** An address without the characters that would end a title, a link or a table's cell. */
const written = (address) => address.replace(/[\s"'`()[\]<>|\\]/g, (c) => "%" + c.charCodeAt(0).toString(16).toUpperCase().padStart(2, "0"));

// MARK: how they look

/** What is going on: "save " or "refresh " and the image → {busy} or {problem}. */
const states = new Map();
/** Goes up whenever images would look different although the note didn't change. */
export const look = { changes: 0 };
/** How often a file in imgs was replaced, by name, so that the page gets it again. */
const versions = new Map();
const nameOf = (path) => path.split("/").pop().normalize("NFC").toLowerCase();
export const versionOf = (path) => versions.get(nameOf(path)) || 0;

/** What stands in for an image that is still on its site. `live`: in the editor, where it can be saved. */
export function boxHTML(src, live) {
  const address = plain(src), site = siteOf(address), state = states.get("save " + address);
  const text = state?.problem ?? (state ? `Saving the image from ${site}…` : `Image from ${site}`);
  const button = live && !state?.busy ? ` <button type="button" data-save="${escapeHTML(address)}" title="Gets the image from ${escapeHTML(site)} and keeps it in Memo's image storage">${state ? "Try Again" : "Save a Copy"}</button>` : "";
  return `<span class="md-image-web" title="${escapeHTML(address)}">${escapeHTML(text)}${button}</span>`;
}
/** The line above a saved image: where it is from, and Refresh. */
export function captionHTML(src, source) {
  const site = escapeHTML(siteOf(source));
  return `<span class="md-image-from" title="${escapeHTML(source)}">${site} · ${states.has("refresh " + src) ? "Refreshing…"
    : `<button type="button" data-refresh="${escapeHTML(src)}" data-source="${escapeHTML(source)}" title="Gets the image from ${site} again, in place of this copy">Refresh</button>`}</span>`;
}

// MARK: saving and refreshing

let current = null;
function draw() { look.changes++; current?.view.dispatch({ effects: redraw.of(null) }); }

function save(address) {
  if (states.get("save " + address)?.busy) return;
  states.set("save " + address, { busy: true });
  send("saveImage", { url: address });
  draw();
}
function refresh(src, source) {
  if (states.has("refresh " + src)) return;
  states.set("refresh " + src, { busy: true });
  send("refreshImage", { src, url: source });
  draw();
}
/** The buttons, in the note's lines and in its tables. The editor doesn't get their clicks. */
export function listen(area) {
  const button = (e) => e.target.closest?.("[data-save], [data-refresh]");
  area.addEventListener("mousedown", (e) => { if (button(e)) { e.preventDefault(); e.stopPropagation(); } }, true);
  area.addEventListener("click", (e) => {
    const { save: address, refresh: src, source } = button(e)?.dataset ?? {};
    if (address) save(address); else if (src) refresh(src, source);
  }, true);
}

/** The note's images: [{node, image}]. */
function imagesIn(state) {
  const tree = ensureSyntaxTree(state, state.doc.length, 200) || syntaxTree(state), out = [];
  tree.iterate({ enter(ref) { if (ref.name == "Image") { out.push({ node: ref.node, image: readImage(ref.node, (a, b) => state.sliceDoc(a, b)) }); return false; } } });
  return out;
}
/** Makes the images that `fits` picks show the file at `address`, and remember `source`. False if there are none. */
function lead(view, fits, address, source) {
  const changes = [];
  for (const { node, image } of imagesIn(view.state)) {
    if (!image.src || !fits(image)) continue;
    const url = node.getChild("URL"), title = node.getChild("LinkTitle");
    const words = image.title.replace(/(?:^|\s+)https?:\/\/\S+$/i, "").replace(/"/g, "'"), rest = `${address} "${words ? words + " " : ""}${written(source)}"`;
    if (view.state.sliceDoc(node.from, node.from + 3) == "![[") {
      // ![[address|words|300]] can't have a title.
      const after = view.state.sliceDoc(url.to, node.to - 2);
      changes.push({ from: node.from, to: node.to, insert: `![${/^\\?\|\d+(?:x\d+)?$/.test(after) ? after : after.replace(/^\\?\|/, "")}](${rest})` });
    } else changes.push({ from: url.from, to: title?.to ?? url.to, insert: rest });
  }
  // An undo step of its own.
  if (changes.length) view.dispatch({ changes, userEvent: "input.image", annotations: isolateHistory.of("full") });
  return changes.length > 0;
}

/** The app answers a save: the new file's address in the note and where it came from, or what went wrong. False if the note no longer has the image. */
export function imageSaved(view, { url, address, source, problem }) {
  if (problem) states.set("save " + url, { problem }); else states.delete("save " + url);
  const placed = !problem && lead(view, (image) => isWeb(image.src) && plain(image.src) == url, address, source);
  draw();
  return placed;
}
/** The app answers a refresh. There is an address only if the copy is a new file, since the site now has another type of image. */
export function imageRefreshed(view, { src, url, address }) {
  states.delete("refresh " + src);
  const placed = !!address && lead(view, (image) => image.src == src && image.source == url, address, url);
  draw();
  return placed;
}
/** A file in imgs was replaced, from this note or another. */
export function imageChanged(name) {
  versions.set(nameOf(name), versionOf(name) + 1);
  draw();
}

// MARK: the ones the person adds

/** Addresses the person has just written or pasted, as an image and nothing else. A longer text may be someone else's. */
const mine = new Set();
export const webImages = ViewPlugin.fromClass(class {
  constructor(view) { this.view = view; this.timer = null; current = this; mine.clear(); states.clear(); }
  update(u) {
    for (const tr of u.transactions) if (tr.docChanged && tr.isUserEvent("input") && !tr.isUserEvent("input.image")) this.note(tr);
    if (mine.size && (u.docChanged || u.selectionSet || u.focusChanged)) { clearTimeout(this.timer); this.timer = setTimeout(() => this.check(), 500); }
  }
  note(tr) {
    const { state } = tr;
    tr.changes.iterChangedRanges((_a, _b, from, to) => {
      const text = state.sliceDoc(from, to), a = from + text.length - text.trimStart().length, b = Math.max(a, from + text.trimEnd().length);
      const line = state.doc.lineAt(a);
      if (!text.trim() || b > line.to || !line.text.includes("![")) return;
      (ensureSyntaxTree(state, line.to, 50) || syntaxTree(state)).iterate({ from: a, to: b, enter(ref) {
        if (ref.name != "Image" || ref.from > a || ref.to < b) return;
        const { src } = readImage(ref.node, (x, y) => state.sliceDoc(x, y));
        if (isWeb(src)) mine.add(plain(src));
      } });
    });
  }
  check() {
    let writing = false;
    const ready = new Set();
    for (const { node, image } of imagesIn(this.view.state)) {
      if (!isWeb(image.src) || !mine.has(plain(image.src))) continue;
      // Not while its address is still being typed.
      if (this.view.hasFocus && this.view.state.selection.ranges.some((r) => r.from < node.to && r.to > node.from)) writing = true;
      else ready.add(plain(image.src));
    }
    if (!writing) mine.clear();
    for (const address of ready) { mine.delete(address); save(address); }
  }
  destroy() { clearTimeout(this.timer); if (current == this) current = null; }
});
