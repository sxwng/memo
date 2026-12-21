// The note's outline, which the sidebar shows: its headings as plain text, and which one you are at.
import { headingsOf } from "./links.js";
import { renderInline } from "./render.js";
import { showLine } from "./preview.js";
import { context } from "./context.js";
import { send } from "./bridge.js";

const WAIT = 200;
const SUP = { 0: "⁰", 1: "¹", 2: "²", 3: "³", 4: "⁴", 5: "⁵", 6: "⁶", 7: "⁷", 8: "⁸", 9: "⁹", "+": "⁺", "-": "⁻", "−": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", n: "ⁿ", i: "ⁱ" };
const SUB = { 0: "₀", 1: "₁", 2: "₂", 3: "₃", 4: "₄", 5: "₅", 6: "₆", 7: "₇", 8: "₈", 9: "₉", "+": "₊", "-": "₋", "−": "₋", "=": "₌", "(": "₍", ")": "₎", a: "ₐ", e: "ₑ", o: "ₒ", x: "ₓ", h: "ₕ", i: "ᵢ", j: "ⱼ", k: "ₖ", l: "ₗ", m: "ₘ", n: "ₙ", p: "ₚ", r: "ᵣ", s: "ₛ", t: "ₜ", u: "ᵤ", v: "ᵥ" };

/** An equation as plain text, read from the MathML that KaTeX makes: x^2 is x², and x^{ab} is x^(ab). */
function mathText(node) {
  const kids = [...node.children], all = () => kids.map(mathText).join("");
  const wrap = (text) => ([...text].length > 1 ? `(${text})` : text);
  const script = (table, mark, text) => ([...text].every((c) => table[c]) ? [...text].map((c) => table[c]).join("") : mark + wrap(text));
  switch (node.localName) {
    case "annotation": return "";
    case "msup": return mathText(kids[0]) + script(SUP, "^", mathText(kids[1]));
    case "msub": return mathText(kids[0]) + script(SUB, "_", mathText(kids[1]));
    case "msubsup": return mathText(kids[0]) + script(SUB, "_", mathText(kids[1])) + script(SUP, "^", mathText(kids[2]));
    case "mfrac": return wrap(mathText(kids[0])) + "/" + wrap(mathText(kids[1]));
    case "msqrt": return "√" + wrap(all());
    case "mroot": return "√" + wrap(mathText(kids[0]));
    case "mover": case "munder": case "munderover": return mathText(kids[0]);
    default: return kids.length ? all() : node.textContent;
  }
}

/** A heading as the sidebar shows it, without symbols, and with its equations as plain text. */
export function headingLabel(text) {
  const box = document.createElement("div");
  box.innerHTML = renderInline(text, { folder: context.folder, index: context.index });
  for (const katex of box.querySelectorAll(".katex")) katex.replaceWith(mathText(katex.querySelector("math") || katex));
  return box.textContent.replace(/\u200b/g, "").replace(/\s+/g, " ").trim();
}

/** `view()` gives the editor and `scroller` what the note scrolls in. Nothing is sent while the sidebar shows something else. */
export function makeOutline({ view, scroller }) {
  let on = false, timer = 0, headings = [], sent = "", at = -2;
  function update() {
    clearTimeout(timer);
    timer = 0;
    if (!on) return;
    headings = headingsOf(view().state.doc.toString());
    const items = headings.map((h) => ({ title: headingLabel(h.text) || "Untitled", depth: h.depth })), key = JSON.stringify(items);
    if (key != sent) { sent = key; send("outline", { items }); }
    follow();
  }
  /**
   * The heading the cursor is under, or when the cursor has been scrolled out of sight, the one at the top of the page.
   * Measured when the editor measures: reading the page in between can upset a scroll it is making.
   */
  function follow() {
    if (!on) return;
    view().requestMeasure({
      key: "outline",
      read(v) {
        const { head } = v.state.selection.main, box = scroller.getBoundingClientRect(), block = v.lineBlockAt(head), y = v.documentTop + block.top;
        return y + block.height > box.top && y < box.bottom ? head : v.lineBlockAtHeight(box.top + 40 - v.documentTop).from;
      },
      write(pos) {
        let now = -1;
        while (now + 1 < headings.length && headings[now + 1].from <= pos) now++;
        if (now != at) { at = now; send("outlineAt", { at }); }
      },
    });
  }
  let waiting = false;
  scroller.addEventListener("scroll", () => { if (on && !waiting) { waiting = true; requestAnimationFrame(() => { waiting = false; follow(); }); } }, { passive: true });
  return {
    /** Starts or stops sending, and sends everything again: for another note, or when the sidebar shows the outline. */
    set(want) { on = want; sent = ""; at = -2; update(); },
    /** Goes to the heading that is number `i` in the outline. */
    go(i) {
      if (timer || !headings.length) update(); // where headings are may have changed since
      if (!headings[i]) return false;
      showLine(view(), headings[i].from);
      follow();
      return true;
    },
    changed() { if (on && !timer) timer = setTimeout(update, WAIT); },
    follow,
  };
}
