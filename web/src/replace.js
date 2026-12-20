// Settings → Replacements: --> becomes → once what was typed is complete, that is, when something else is typed after it.
import { StateField, StateEffect } from "@codemirror/state";
import { isolateHistory } from "@codemirror/commands";
import { syntaxTree } from "@codemirror/language";
import { unfinishedMath } from "./math.js";

let entries = new Map(), longest = 0;
/** What to replace, as [[typed, becomes], …]; none when the setting is off. */
export function setReplacements(list) {
  entries = new Map(list);
  longest = Math.max(0, ...list.map(([typed]) => typed.length));
}

const WORD = /[\p{L}\p{M}\p{N}_]/u;
const RUN = /[-=<>!~+/|\\]/; // symbols that come in rows: a --> inside ---> or <!--> isn't an arrow
const SYMBOLS = /^[-=<>!~+/|\\.]+$/;
const ENDS = /[\s.,;:!?)\]}"'”’]/;

/** What `typed` becomes. Om and OMW aren't entries, but Omw is omw at the start of a sentence. */
function becomes(typed) {
  const exact = entries.get(typed);
  if (exact != null) return exact;
  const small = typed[0].toLowerCase() + typed.slice(1), found = small != typed ? entries.get(small) : null;
  return found && found[0].toUpperCase() + found.slice(1);
}

/** The replacement that typing `next` after `before` (the line up to the cursor) completes, as {from, to, insert}, or null. */
export function findReplacement(before, next) {
  if (!entries.size || !before || /\s$/.test(before)) return null;
  for (let length = Math.min(longest, before.length); length > 0; length--) {
    const from = before.length - length, typed = before.slice(from), insert = becomes(typed);
    if (insert != null && allowed(before.slice(0, from), typed, next)) return { from, to: before.length, insert };
  }
  return null;
}
function allowed(ahead, typed, next) {
  const prev = [...ahead.slice(-2)].pop() || "";
  if (prev == "\\") return false; // written as it is on purpose
  // Symbols are complete when anything else follows, so a-->b works; words and codes such as (c) when the word ends.
  if (SYMBOLS.test(typed)) {
    if (RUN.test(next) || next == typed.at(-1) || RUN.test(prev) || prev == typed[0]) return false;
  } else if (!ENDS.test(next)) return false;
  for (const other of entries.keys()) if (other.startsWith(typed + next)) return false; // it may still become that one
  if (/[\p{L}\p{N}(]/u.test(typed[0]) && WORD.test(prev)) return false; // f(c), 11/2
  if (/\d/.test(typed[0]) && /[\/.,:-]/.test(prev)) return false; // 2026/1/2
  if (/^--+$/.test(typed)) {
    if (/^[\s|:-]*$/.test(ahead)) return false; // a divider, or the line under a table's head
    if (WORD.test(next) && !WORD.test(prev)) return false; // --help
  }
  const letter = /^\(([a-z])\)$/i.exec(typed)?.[1];
  if (letter && ahead.includes(`(${String.fromCharCode(letter.charCodeAt(0) - 1)})`)) return false; // (a) one, (b) two, (c) three
  if (/(?:\w:\/\/|\bwww\.)\S*$/i.test(ahead) || /<!--/.test(ahead)) return false;
  return unfinishedMath(ahead) < 0 && (ahead.replace(/\\`/g, "").match(/`/g) || []).length % 2 == 0;
}

const done = StateEffect.define();
/** What was replaced, and places where that was undone (left alone from then on). */
export const replaced = StateField.define({
  create: () => ({ made: [], left: [] }),
  update(value, tr) {
    if (!tr.docChanged) return value;
    let { made, left } = value;
    left = left.map((p) => ({ from: tr.changes.mapPos(p.from, 1), to: tr.changes.mapPos(p.to, -1) })).filter((p) => p.from < p.to);
    const kept = [];
    for (const m of made) {
      const at = { ...m, from: tr.changes.mapPos(m.from, -1), to: tr.changes.mapPos(m.to, 1) }, text = tr.state.sliceDoc(at.from, at.to);
      if (text == m.insert) kept.push(at);
      else if (tr.isUserEvent("undo") && text == m.typed) left = [...left, { from: at.from, to: at.to }];
    }
    made = kept.slice(-50);
    for (const e of tr.effects) if (e.is(done)) made.push(e.value);
    return { made, left };
  },
});

const NOT_HERE = /^(FencedCode|CodeBlock|InlineCode|BlockMath|InlineMath|NoteLink|Image|URL|Autolink|HTMLTag|HTMLBlock|Comment)$/;
/** (a) and (b) on the lines above make (c) the next of them. */
function listed(state, line, typed) {
  const letter = /^\(([b-z])\)$/i.exec(typed)?.[1], before = letter && `(${String.fromCharCode(letter.charCodeAt(0) - 1)})`;
  for (let n = line.number - 1; letter && n > 0 && n >= line.number - 30; n--) if (state.doc.line(n).text.trimStart().startsWith(before)) return true;
  return false;
}

/** The change to make after `next` was typed at `pos`, or null. It is a step of its own, so one ⌘Z brings back what was typed. */
export function replacementBefore(state, pos, next) {
  const line = state.doc.lineAt(pos), start = Math.max(line.from, pos - 2000), found = findReplacement(state.sliceDoc(start, pos), next);
  if (!found) return null;
  const from = start + found.from, to = pos, typed = state.sliceDoc(from, to), { insert } = found;
  if (listed(state, line, typed) || state.field(replaced).left.some((p) => p.from < to && p.to > from)) return null;
  let blocked = false;
  syntaxTree(state).iterate({ from, to, enter(n) { if (NOT_HERE.test(n.name) && n.from < to && n.to > from) blocked = true; } });
  if (blocked) return null;
  return {
    typed, changes: { from, to, insert }, effects: done.of({ from, to: from + insert.length, typed, insert }),
    annotations: isolateHistory.of("full"), userEvent: "input.replace",
  };
}

/** In a table cell, which is edited as plain text: replaces what ends right before the cursor, `behind` characters back. */
export function replaceInCell(next, behind) {
  const chosen = getSelection(), node = chosen.anchorNode, at = chosen.anchorOffset;
  if (!chosen.isCollapsed || node?.nodeType != 3) return;
  const end = at - behind, found = findReplacement(node.data.slice(0, end).replace(/\u00a0/g, " "), next);
  if (!found) return;
  chosen.setBaseAndExtent(node, found.from, node, end);
  document.execCommand("insertText", false, found.insert.replace(/\s*\n\s*/g, " "));
  if (behind) chosen.modify("move", "forward", "character");
}
