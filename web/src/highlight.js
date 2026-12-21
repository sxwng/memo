// Colored highlights: ==text== is yellow, and a colored dot after the first == gives another color, as in ==🟢text==.
// Other apps show the dot, so the color isn't lost there; Memo hides it unless the cursor is in the highlight.

/** In the order of the menus. Mirrored by HighlightColor in Settings.swift. */
export const HIGHLIGHTS = [
  { id: "yellow", label: "Yellow", dot: "🟡" }, { id: "orange", label: "Orange", dot: "🟠" }, { id: "red", label: "Red", dot: "🔴" },
  { id: "purple", label: "Purple", dot: "🟣" }, { id: "blue", label: "Blue", dot: "🔵" }, { id: "green", label: "Green", dot: "🟢" },
];
const DOTS = HIGHLIGHTS.map((h) => h.dot).join("|");
const DOT = new RegExp(`^(${DOTS})\\uFE0F?(?: (?=\\S))?`, "u"), MARKED = new RegExp(`==(?:${DOTS})\\uFE0F? ?(?!\\s|==|$)`, "gu");

/** What is typed for a color: nothing for yellow, which plain ==text== already is. */
export const dotOf = (id) => (id == "yellow" ? "" : HIGHLIGHTS.find((h) => h.id == id)?.dot ?? "");

/** Reads what is between the ==s: its color, how long the dot is, and whether there is something to hide it from. */
export function readHighlight(text) {
  const m = DOT.exec(text);
  if (!m) return { color: "yellow", length: 0, hides: false };
  return { color: HIGHLIGHTS.find((h) => h.dot == m[1]).id, length: m[0].length, hides: text.length > m[0].length };
}
export const highlightClass = (color) => "md-highlight" + (color == "yellow" ? "" : " hl-" + color);

/** A text without its highlights' dots. Mirrored by NoteScan.plain in NoteLinks.swift. */
export const withoutDots = (text) => (text.includes("==") ? text.replace(MARKED, "==") : text);

/** Whether == typed at the end of `before` starts a highlight: not a==b, ===, or the end of one that is open. */
export function opensHighlight(before) {
  if (!/(?:^|[^=\p{L}\p{N}\\])==$/u.test(before)) return false;
  return (before.slice(0, -2).replace(/`+[^`]*`+/g, "").match(/==(?=\S)|(?<=\S)==/g) || []).length % 2 == 0;
}
