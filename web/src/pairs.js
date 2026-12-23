// Closing brackets and quotes as they are opened. Pure functions on the editor state; editor.js wires them up.
import { StateField, StateEffect, MapMode } from "@codemirror/state";

const CLOSE = { "(": ")", "[": "]", "{": "}", "<": ">", '"': '"', "'": "'", "`": "`", $: "$" };
const QUOTES = new Set(['"', "'", "`", "$"]);
/** Typed right after these, the symbol was not a bracket after all: a < b, x <= y, cout <<, $5. */
const NOT_BRACKET = { "<": /[\s=<\-\d]/, $: /[\s\d]/ };

const placed = StateEffect.define();
/** Where closing symbols were added automatically. Only those are typed over, and only on the cursor's line. */
export const closers = StateField.define({
  create: () => [],
  update(places, tr) {
    if (tr.docChanged && places.length) places = places.map((p) => tr.changes.mapPos(p, 1, MapMode.TrackAfter)).filter((p) => p != null);
    for (const e of tr.effects) if (e.is(placed)) places = [...places, ...e.value];
    if (places.length) {
      const line = tr.state.doc.lineAt(tr.state.selection.main.head);
      const kept = places.filter((p) => p >= line.from && p <= line.to);
      if (kept.length != places.length) places = kept;
    }
    return places;
  },
});

/** Marks symbols put there for the person, so that typing them goes over them. */
export const closersAt = (places) => placed.of(places);

/** Languages where these stand alone: a lifetime 'a, a quoted list '(1 2), 4'b0011, a ``quotation'', a `define. */
const LONE = { "'": new Set(["rust", "ocaml", "haskell", "scheme", "latex", "verilog", "vhdl"]), "`": new Set(["ocaml", "scheme", "latex", "verilog"]) };

/** Where < opens something in code; elsewhere it means "less than". */
function opensAngle(language, before) {
  if (language == "html") return true;
  if (language == "cpp" || language == "h") return /#\s*include\s*$|\b(template|std::\w+|vector|array|deque|list|map|set|multimap|multiset|unordered_\w+|pair|tuple|queue|priority_queue|stack|optional|variant|function|span|\w+_ptr|\w+_cast|make_\w+|numeric_limits|hash|less|greater)\s*$/.test(before);
  if (language == "c") return /#\s*include\s*$/.test(before);
  if (["typescript", "tsx", "swift", "rust", "csharp", "kotlin", "dart"].includes(language)) return /(^|[^\w.])[A-Z]\w*[a-z]\w*$|\b(function|func|type|interface|class|struct|enum)\s+\w+$/.test(before);
  if (language == "java") return /(^|[^\w.])[A-Z]\w*[a-z]\w*$|\b(public|private|protected|static|final)\s$/.test(before);
  return false;
}

/**
 * What typing `text` at [from, to) does, or null to just type it.
 * `language` is null in text, "math" in an equation, and the language's name ("" if unknown) inside a code block.
 */
export function typePair(state, from, to, text, language) {
  const { doc } = state, line = doc.lineAt(from), before = line.text.slice(0, from - line.from);
  const prev = before.slice(-1), next = state.sliceDoc(to, to + 1);
  if (from != to) return null;
  const auto = state.field(closers, false) || [];

  if (auto.includes(from) && next == text && !(prev == "\\" && QUOTES.has(text))) return { selection: { anchor: from + 1 }, userEvent: "input.type" };
  if (auto.includes(from) && NOT_BRACKET[prev]?.test(text) && next == CLOSE[prev]) {
    return { changes: { from, to: from + 1, insert: text }, selection: { anchor: from + 1 }, userEvent: "input.type" };
  }

  const close = CLOSE[text];
  if (!close || prev == "\\" || (next && !/[\s)\]}>"'`$,.;:!?]/.test(next))) return null;
  const add = (insert, places) => ({ changes: { from, insert }, selection: { anchor: from + text.length }, effects: placed.of(places), userEvent: "input.type" });
  if (language == "math" && !"([{".includes(text)) return null; // there, < is "less than"
  const code = language != null;
  if (text == "<") return !code || opensAngle(language, before) ? add("<>", [from + 1]) : null;
  if (QUOTES.has(text)) {
    if (code ? text == "$" : text == "'") return null; // an apostrophe, or a shell variable
    if (LONE[text]?.has(language) || ((language == "matlab" || language == "julia") && text == "'" && /[\])}.]/.test(prev))) return null; // A(1)' is a transpose
    if (code && language == "python" && text != "`" && before.endsWith(text + text) && before.slice(-3, -2) != text) {
      return add(text.repeat(4), [from + 1, from + 2, from + 3]);
    }
    const word = /[\p{L}\p{N}_]+$/u.exec(before)?.[0];
    const prefix = code && /^(?:[rbfu]{1,2}|u8|L|LR)$/i.test(word || "");
    const open = (before.match(new RegExp(`(?<!\\\\)\\${text}`, "g")) || []).length % 2;
    if (prev == text || open || (word && !prefix)) return null;
  }
  return add(text + close, [from + 1]);
}

/** Delete between an empty pair removes both halves. */
export function deletePair(state) {
  const { main } = state.selection;
  if (!main.empty || !main.head) return null;
  const pair = state.sliceDoc(main.head - 1, main.head + 1);
  if (pair.length < 2 || CLOSE[pair[0]] != pair[1]) return null;
  return { changes: { from: main.head - 1, to: main.head + 1 }, userEvent: "delete.backward" };
}

/** Typing a symbol over selected text puts it around the text. */
export function wrapSelection(state, from, to, text, language, pairing) {
  const marks = { "*": "*", _: "_", "=": "=", "~": "~", "`": "`", $: "$" };
  const inText = { ...marks, ...(pairing ? { "(": ")", "[": "]", "{": "}", "<": ">", '"': '"' } : {}) };
  const inCode = pairing ? { "(": ")", "[": "]", "{": "}", '"': '"', "'": "'" } : {};
  const inMath = pairing ? { "(": ")", "[": "]", "{": "}" } : {};
  const close = (language == null ? inText : language == "math" ? inMath : inCode)[text];
  if (from == to || !close || state.sliceDoc(from, to).includes("\n")) return null;
  return { changes: [{ from, insert: text }, { from: to, insert: close }], selection: { anchor: from + 1, head: to + 1 }, userEvent: "input.type" };
}
