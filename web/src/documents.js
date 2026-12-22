// The icon after a heading that is also in a PDF, and the card that shows the pages. The app finds which: see
// Sources/Memo/Documents. Nothing about it is written in the note.
import { StateEffect, StateField, MapMode } from "@codemirror/state";
import { EditorView, Decoration, WidgetType } from "@codemirror/view";
import { headingsOf } from "./links.js";
import { folds } from "./folds.js";
import { make } from "./dom.js";
import { send } from "./bridge.js";

const ICON = '<svg viewBox="0 0 16 16" aria-hidden="true"><path d="M4.2 1.8h5L12.6 5.2v8.2a.9.9 0 0 1-.9.9H4.2a.9.9 0 0 1-.9-.9V2.7a.9.9 0 0 1 .9-.9Z M9 2v3.4h3.4 M5.6 8.4h4.8 M5.6 11h4.8"/></svg>';
const open = ({ path, page, y }) => send("document", { path, page, ...(y == null ? {} : { y }) });
const said = (d) => `${d.name}, ${d.pages}`;
const PLUS = ICON.replace(/ M5\.6 8\.4h4\.8.*"/, ' M5.6 9.6h4.8 M8 7.2v4.8"');
/** The page that is open in the viewer: {path, name, page, pages, y}, or null. */
let viewed = null;
const pin = ({ heading, nth }) => send("pin", { heading, nth, path: viewed.path, page: viewed.page, ...(viewed.y == null ? {} : { y: viewed.y }) });

/** What an icon's element stands for: {pos, heading, documents}. */
const known = new WeakMap();

class PagesWidget extends WidgetType {
  constructor(link) { super(); this.link = link; this.key = JSON.stringify(link.documents); }
  eq(o) { return o.key == this.key && o.link.heading == this.link.heading; }
  toDOM() {
    const dom = document.createElement("span");
    dom.className = "md-pages";
    dom.dataset.pages = "";
    dom.innerHTML = ICON;
    dom.setAttribute("role", "button");
    dom.setAttribute("aria-label", "In " + this.link.documents.map(said).join("; "));
    dom.addEventListener("mousedown", (e) => { if (e.button) return; e.preventDefault(); e.stopPropagation(); open(this.link.documents[0]); });
    known.set(dom, this.link);
    return dom;
  }
  ignoreEvent() { return true; }
}

/** Stands after a heading that isn't linked, and shows when the pointer is on the heading: it links it to the open page. */
class AddWidget extends WidgetType {
  constructor(heading, nth) { super(); Object.assign(this, { heading, nth, says: `Link to ${said(viewed)}` }); }
  eq(o) { return o.heading == this.heading && o.nth == this.nth && o.says == this.says; }
  toDOM() {
    const dom = document.createElement("span");
    dom.className = "md-pages-add";
    dom.innerHTML = PLUS;
    dom.title = this.says;
    dom.setAttribute("role", "button");
    dom.setAttribute("aria-label", this.says);
    dom.addEventListener("mousedown", (e) => { if (e.button) return; e.preventDefault(); e.stopPropagation(); if (viewed) pin(this); });
    return dom;
  }
  ignoreEvent() { return true; }
}

const change = StateEffect.define(), look = StateEffect.define();
/** The note's headings, with which of those that say the same each is. */
function numbered(doc) {
  const seen = new Map();
  return headingsOf(doc.toString()).map((h) => { const nth = seen.get(h.text) || 0; seen.set(h.text, nth + 1); return { ...h, nth }; });
}
function build(state, links) {
  const { lines } = state.field(folds), marks = [], kept = [];
  for (const link of links) {
    const line = state.doc.lineAt(link.pos);
    if (line.from != link.pos || !/^#{1,6}[ \t]+\S/.test(line.text) || kept.at(-1)?.pos == link.pos) continue;
    kept.push(link);
    // What a collapsed heading hides starts at the end of its line, and would hide an icon that comes after that place too.
    marks.push(Decoration.widget({ widget: new PagesWidget(link), side: lines.includes(link.pos) ? -1 : 1 }).range(line.to));
  }
  if (viewed) {
    const linked = new Set(kept.map((l) => l.pos));
    for (const { text, from, nth } of numbered(state.doc)) {
      if (!linked.has(from)) marks.push(Decoration.widget({ widget: new AddWidget(text, nth), side: lines.includes(from) ? -1 : 1 }).range(state.doc.lineAt(from).to));
    }
  }
  return { links: kept, marks: Decoration.set(marks, true) };
}
/** The headings that are linked, by the start of their line. */
export const linkedHeadings = StateField.define({
  create: () => ({ links: [], marks: Decoration.none }),
  update(value, tr) {
    let { links } = value;
    for (const e of tr.effects) if (e.is(change)) return build(tr.state, e.value); else if (e.is(look)) return build(tr.state, links);
    if (!links.length && !viewed) return value;
    if (tr.docChanged) links = links.map((l) => ({ ...l, pos: tr.changes.mapPos(l.pos, 1, MapMode.TrackAfter) })).filter((l) => l.pos != null).sort((a, b) => a.pos - b.pos);
    return tr.docChanged || tr.startState.field(folds) != tr.state.field(folds) ? build(tr.state, links) : value;
  },
  provide: (field) => EditorView.decorations.from(field, (value) => value.marks),
});

/** Marks the headings in `list`, found by what they say and which of those that say the same they are. */
export function setLinked(view, list) {
  const wanted = new Map(list.map((l) => [l.nth + " " + l.heading, l])), links = [];
  for (const { text, from, nth } of numbered(view.state.doc)) {
    const link = wanted.get(nth + " " + text);
    if (link) links.push({ pos: from, heading: text, nth, documents: link.documents });
  }
  view.dispatch({ effects: change.of(links) });
}
/** The viewer shows another page, or was closed. */
export function setViewed(view, place) { viewed = place; view.dispatch({ effects: look.of(null) }); }
/** Where a heading starts, or null. */
export const placeOf = (doc, heading, nth) => numbered(doc).find((h) => h.text == heading && h.nth == nth)?.from ?? null;

const picture = ({ path, page, y }) => `memo://document/${path.split("/").map(encodeURIComponent).join("/")}.pdf?page=${page}&y=${y ?? 0}`;
/** Fills the card of an icon: a picture of the page, and each document with its pages. Pointing at one shows its page. */
export function fillPages(icon, card, close) {
  const link = known.get(icon), { heading, nth, documents } = link, img = make(card, "img", "page-picture");
  img.alt = "";
  img.src = picture(documents[0]);
  img.addEventListener("error", () => img.remove());
  img.addEventListener("click", () => { close(); open(shown); });
  let shown = documents[0];
  for (const d of documents) {
    const row = make(card, "div", "page-row"), go = make(row, "button", "page-name"), drop = make(row, "button", "page-drop", "×");
    go.type = drop.type = "button";
    make(go, "span", "", d.name);
    make(go, "span", "page-number", d.pages);
    go.title = `Open ${said(d)}`;
    go.addEventListener("click", () => { close(); open(d); });
    drop.title = "Wrong page: remove this link";
    drop.setAttribute("aria-label", `Remove the link to ${d.name}`);
    drop.addEventListener("click", () => { close(); send("unlink", { path: d.path, heading, nth }); });
    row.addEventListener("mouseenter", () => { if (shown != d) { shown = d; img.src = picture(d); } });
  }
  const fix = (text, action) => { const b = make(card, "button", "page-fix", text); b.type = "button"; b.addEventListener("click", () => { close(); action(); }); };
  if (viewed && !documents.some((d) => d.path == viewed.path && d.page == viewed.page)) {
    fix(documents.some((d) => d.path == viewed.path) ? `Link to ${viewed.pages} instead` : `Also link to ${said(viewed)}`, () => { if (viewed) pin(link); });
  }
  for (const d of documents) if (d.pinned) fix(documents.length > 1 ? `Let Memo find it in ${d.name}` : "Let Memo find the page", () => send("unpin", { path: d.path, heading, nth }));
}
