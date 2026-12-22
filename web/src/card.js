// The card that shows what a term means, the equation a number stands for, or the pages a heading is on, when the pointer
// rests on it or when asked for from the keyboard.
import { renderInline, renderNote } from "./render.js";
import { context } from "./context.js";
import { make } from "./dom.js";

const WAIT = 350, LINGER = 250, GAP = 6, EDGE = 8, OTHERS = 3;

/**
 * `find(id)` gives the definitions of what is marked with data-term, nearest first; for data-equation, the id is = and the label.
 * What is marked with data-pages has a card of its own, which `pages(element, card, close)` fills. `go(definition)` opens a definition,
 * `follow(link, folder)` a link in the card, and `figure` draws graphs and diagrams.
 */
export function makeCard({ area, find, pages, go, follow, figure }) {
  let card = null, shown = null, target = null, opening = 0, closing = 0, moved = false, spot = null;
  const stay = () => { clearTimeout(closing); closing = 0; };
  const leave = () => { if (card && !closing) closing = setTimeout(remove, LINGER); };
  /** Takes the card away; another that is about to open still does. */
  function remove() {
    stay();
    card?.remove();
    card = shown = target = null;
  }
  function close() {
    clearTimeout(opening);
    remove();
  }

  /** Shows what `id` means beside `rect`. false if it means nothing any more. */
  function open(id, rect) {
    const [first, ...others] = find(id);
    close();
    if (!first) return false;
    shown = first;
    const around = { folder: folderOf(first), index: context.index, partial: true };
    card = make(document.body, "div", "print version");
    card.id = "card";
    card.setAttribute("role", "tooltip");
    make(card, "div", "card-names").innerHTML = first.names.map((n) => renderInline(n, around)).join(", ");
    const body = make(card, "div", "card-body");
    if (first.body) body.innerHTML = renderNote(first.body, around, new Map(), figure);
    else make(body, "div", "card-empty", "Nothing is written after the :: yet.");
    const foot = make(card, "div", "card-foot");
    const link = (d) => { const b = make(foot, "button", "", d.path == context.path ? "This note" : d.path.replaceAll("/", " › ")); b.type = "button"; b.addEventListener("click", () => { close(); go(d); }); };
    link(first);
    if (others.length) {
      make(foot, "span", "", "Also in");
      others.slice(0, OTHERS).forEach(link);
      if (others.length > OTHERS) make(foot, "span", "", `and ${others.length - OTHERS} more`);
    }
    settle(rect);
    return true;
  }
  function openPages(element) {
    close();
    card = make(document.body, "div", "card-pages");
    card.id = "card";
    card.setAttribute("role", "tooltip");
    pages(element, card, close);
    settle(element.getBoundingClientRect());
    return true;
  }
  /** Puts the card beside `rect`, again once its pictures have their size. */
  function settle(rect) {
    const mine = card, place = () => {
      const w = mine.offsetWidth, h = mine.offsetHeight, below = innerHeight - rect.bottom - GAP - EDGE, above = rect.top - GAP - EDGE;
      const y = h <= below || below >= above ? Math.min(rect.bottom + GAP, innerHeight - h - EDGE) : rect.top - GAP - h;
      mine.style.left = Math.max(EDGE, Math.min(rect.left, innerWidth - w - EDGE)) + "px";
      mine.style.top = Math.max(EDGE, y) + "px";
    };
    place();
    for (const img of card.querySelectorAll("img")) img.addEventListener("load", place);
  }
  const folderOf = (d) => d.path.slice(0, Math.max(0, d.path.lastIndexOf("/")));
  /** The part of a term, which may go on to the next line, that the pointer is on. */
  const rectAt = (el, x, y) => [...el.getClientRects()].find((r) => x >= r.left - 1 && x <= r.right + 1 && y >= r.top - 1 && y <= r.bottom + 1) || el.getBoundingClientRect();

  // Typing can move a term under a pointer that is at rest. Only a pointer that really moved asks for a card.
  document.addEventListener("mousemove", (e) => {
    if (spot && (spot[0] != e.screenX || spot[1] != e.screenY)) moved = true;
    spot = [e.screenX, e.screenY];
  }, true);
  document.addEventListener("mouseover", (e) => {
    if (card?.contains(e.target)) { clearTimeout(opening); return stay(); }
    const term = area.contains(e.target) ? e.target.closest("[data-term], [data-equation], [data-pages]") : null;
    if (term && term == target) return stay();
    clearTimeout(opening);
    leave();
    if (!term || e.buttons || !moved) return;
    opening = setTimeout(() => {
      if (!term.isConnected || !moved) return;
      if (term.dataset.pages != null) { openPages(term); target = term; return; }
      const rect = rectAt(term, e.clientX, e.clientY);
      if (open(term.dataset.term ?? "=" + term.dataset.equation, rect)) target = term;
    }, WAIT);
  });
  document.documentElement.addEventListener("mouseleave", () => { clearTimeout(opening); leave(); });
  document.addEventListener("keydown", (e) => {
    if (/^(Shift|Meta|Control|Alt)$/.test(e.key)) return;
    moved = false;
    if (e.key == "Escape" && card) { e.preventDefault(); e.stopPropagation(); }
    close();
  }, true);
  document.addEventListener("mousedown", (e) => {
    if (!card?.contains(e.target)) return close();
    const link = e.target.closest(".card-body .md-link");
    if (!link) return;
    e.preventDefault();
    const folder = folderOf(shown);
    close();
    follow(link.dataset.link || link.getAttribute("href"), folder);
  }, true);
  document.addEventListener("scroll", (e) => { if (card && !card.contains(e.target)) close(); }, { capture: true, passive: true });
  addEventListener("blur", close);
  return { open, close, get isOpen() { return !!card; } };
}
