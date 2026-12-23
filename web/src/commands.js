// Formatting commands and typing behavior: lists that continue, code blocks that close themselves, Tab.
import { EditorSelection, EditorState } from "@codemirror/state";
import { syntaxTree } from "@codemirror/language";
import { INDENT, parseLine, numberMarker, readFence, runnable } from "./syntax.js";
import { dotOf, readHighlight } from "./highlight.js";

/** The fenced block around `pos`, if `pos` is on one of its code lines (not its ``` lines). */
export function codeAt(state, pos) {
  for (const side of [-1, 1]) {
    for (let node = syntaxTree(state).resolveInner(pos, side); node; node = node.parent) {
      if (node.name != "FencedCode") continue;
      const line = state.doc.lineAt(pos).number;
      const first = state.doc.lineAt(node.from).number, last = state.doc.lineAt(node.to).number;
      const { closed } = readFence(node, (a, b) => state.doc.sliceString(a, b));
      return line > first && (line < last || !closed) ? node : null;
    }
  }
  return null;
}

/** The fenced block around `pos`, its ``` lines included. */
export function fenceAt(state, pos) {
  const line = state.doc.lineAt(pos);
  let hit = null;
  syntaxTree(state).iterate({ from: line.from, to: line.to, enter(n) { if (n.name == "FencedCode") hit = n.node; } });
  return hit;
}

// MARK: wrapping text in symbols

export const wrapWith = (open, close = open) => (view) => {
  const { state } = view;
  view.dispatch(state.changeByRange((range) => {
    let { from, to } = range;
    const empty = range.empty;
    if (empty) { const word = state.wordAt(from); if (word) ({ from, to } = word); }
    const text = state.sliceDoc(from, to), n = open.length, m = close.length;
    const before = state.sliceDoc(Math.max(0, from - n), from), after = state.sliceDoc(to, to + m);
    const star = open == "*"; // *italic* inside **bold** isn't italic
    const doubled = star && state.sliceDoc(Math.max(0, from - 2), from) == "**" && state.sliceDoc(Math.max(0, from - 3), from) != "***";
    if (before == open && after == close && !doubled) {
      const shift = EditorSelection.range(range.anchor - n, range.head - n);
      return { changes: [{ from: from - n, to: from }, { from: to, to: to + m }], range: shift };
    }
    if (text.length >= n + m && text.startsWith(open) && text.endsWith(close) && !(star && text.startsWith("**") && !text.startsWith("***"))) {
      return { changes: [{ from, to: from + n }, { from: to - m, to }], range: EditorSelection.range(from, to - n - m) };
    }
    return {
      changes: [{ from, insert: open }, { from: to, insert: close }],
      range: EditorSelection.range(range.anchor + n, range.head + n),
    };
  }), { userEvent: "input.format", scrollIntoView: true });
  view.focus();
  return true;
};

/**
 * Highlights the selection, or the word at the cursor, in a color; "none" takes highlights away. With `toggle`, as from the
 * keyboard, what is highlighted already is cleared instead. Each line gets its own ==s, since they don't reach across items.
 */
export function highlight(view, color, toggle = false) {
  const { state } = view, { doc } = state, open = "==" + dotOf(color);
  if (codeAt(state, state.selection.main.head)) return false;
  const inside = (from, to) => {
    const found = [];
    syntaxTree(state).iterate({ from, to, enter(n) { if (n.name == "Highlight" && (from == to || (n.from < to && n.to > from))) found.push(n.node); } });
    return found.map((node) => {
      const [first, last] = node.getChildren("HighlightMark");
      return { from: node.from, to: node.to, first, last, dot: readHighlight(doc.sliceString(first.to, last.from)).length };
    });
  };
  view.dispatch(state.changeByRange((range) => {
    let { from, to } = range;
    if (range.empty && !inside(from, to).length) {
      const word = state.wordAt(from), line = doc.lineAt(from);
      const before = /==((?:\p{Extended_Pictographic}\uFE0F?)?)$/u.exec(line.text.slice(0, from - line.from));
      if (word) ({ from, to } = word);
      else if (before && doc.sliceString(from, from + 2) == "==") { // an empty pair, just made
        const start = from - before[0].length, clear = toggle || color == "none";
        return { changes: { from: start, to: clear ? from + 2 : from, insert: clear ? "" : open }, range: EditorSelection.cursor(start + (clear ? 0 : open.length)) };
      } else return color == "none" ? { range } : { changes: { from, insert: open + "==" }, range: EditorSelection.cursor(from + open.length) };
    }
    const parts = [];
    for (let line = doc.lineAt(from); ; line = doc.line(line.number + 1)) {
      let a = Math.max(from, line.from + (parseLine(line.text).markTo || 0)), b = Math.min(to, line.to);
      const text = a < b ? doc.sliceString(a, b) : "";
      a += /^\s*/.exec(text)[0].length; b -= /\s*$/.exec(text)[0].length;
      const old = a < b || from == to ? inside(a, Math.max(a, b)) : [];
      if ((a < b || old.length) && !codeAt(state, line.from) && !/^\s*(`{3,}|~{3,}|\$\$)/.test(line.text)) parts.push({ a, b, old, whole: old.length == 1 && old[0].from <= a && old[0].to >= b });
      if (line.to >= to) break;
    }
    const clear = color == "none" || (toggle && parts.every((p) => p.whole)), done = new Set(), changes = [];
    const unmark = (h) => { if (!done.has(h.from)) changes.push({ from: h.first.from, to: h.first.to + h.dot }, { from: h.last.from, to: h.last.to }); done.add(h.from); };
    for (const { a, b, old, whole } of parts) {
      if (clear) old.forEach(unmark);
      else if (whole) { if (!done.has(old[0].from)) changes.push({ from: old[0].first.to, to: old[0].first.to + old[0].dot, insert: dotOf(color) }); done.add(old[0].from); }
      else {
        const line = doc.lineAt(a), near = old.filter((h) => h.from >= line.from && h.to <= line.to);
        old.forEach(unmark);
        changes.push({ from: Math.min(a, ...near.map((h) => h.from)), insert: open }, { from: Math.max(b, ...near.map((h) => h.to)), insert: "==" });
      }
    }
    if (!changes.length) return { range };
    const set = state.changes(changes), place = (pos) => set.mapPos(pos, pos == to && from < to ? -1 : 1);
    return { changes: set, range: EditorSelection.range(place(range.anchor), place(range.head)) };
  }), { userEvent: "input.format", scrollIntoView: true });
  view.focus();
  return true;
}

// MARK: line prefixes

function selectedLines(state) {
  const lines = new Map();
  for (const range of state.selection.ranges) {
    for (let pos = range.from; ;) {
      const line = state.doc.lineAt(pos);
      lines.set(line.number, line);
      if (line.to >= range.to) break;
      pos = line.to + 1;
    }
  }
  return [...lines.values()];
}

function editLines(view, edit) {
  const changes = [];
  selectedLines(view.state).forEach((line, i) => {
    const change = edit(line, parseLine(line.text), i);
    if (change) changes.push({ from: line.from + change.from, to: line.from + change.to, insert: change.insert });
  });
  if (changes.length) {
    const set = view.state.changes(changes);
    view.dispatch({ changes: set, selection: view.state.selection.map(set, 1), userEvent: "input.format" });
  }
  view.focus();
  return true;
}

export const heading = (depth) => (view) => editLines(view, (_line, info) => {
  const same = info.kind == "heading" && info.depth == depth;
  return { from: info.kind == "heading" ? 0 : info.markFrom, to: info.markTo, insert: same || !depth ? "" : "#".repeat(depth) + " " };
});

export const list = (kind) => (view) => {
  const all = selectedLines(view.state).every((l) => parseLine(l.text).kind == kind);
  let n = 0;
  return editLines(view, (line, info) => {
    if (!line.length && selectedLines(view.state).length > 1) return null;
    n++;
    const insert = all ? "" : kind == "bullet" ? "- " : kind == "check" ? "[-] " : `${n}. `;
    return { from: info.markFrom, to: info.markTo, insert };
  });
};

export const quote = (view) => {
  const all = selectedLines(view.state).every((l) => parseLine(l.text).kind == "quote");
  return editLines(view, (_line, info) => (all ? { from: 0, to: info.markTo, insert: "" } : { from: 0, to: 0, insert: "> " }));
};

/** Puts `text` on its own lines at the cursor; `cursor` is where in it to leave the cursor. */
export function insertBlock(view, text, cursor, at = view.state.selection.main.head) {
  const { doc } = view.state, line = doc.lineAt(at);
  const before = line.length ? "\n" : "";
  const next = line.number < doc.lines ? "" : "\n";
  const from = line.length ? line.to : line.from;
  const start = from + before.length;
  view.dispatch({ changes: { from, insert: before + text + next }, selection: { anchor: start + cursor }, userEvent: "input.format", scrollIntoView: true });
  view.focus();
  return true;
}

export const insertCode = (language) => (view) => {
  const { state } = view, { main } = state.selection, open = "```" + language + "\n";
  if (main.empty) return insertBlock(view, open + "\n```", open.length);
  const from = state.doc.lineAt(main.from).from, to = state.doc.lineAt(main.to).to;
  view.dispatch({ changes: [{ from, insert: open }, { from: to, insert: "\n```" }], selection: { anchor: to + open.length }, userEvent: "input.format" });
  view.focus();
  return true;
};
export const insertTable = (view) => insertBlock(view, "| Column 1 | Column 2 |\n| --- | --- |\n|  |  |", 2);
export const insertMath = (view) => (view.state.selection.main.empty ? insertBlock(view, "$$\n\n$$", 3) : wrapWith("$")(view));

// MARK: Return

/** The items of the numbered list `of` belongs to, from line `n` on (or back, with step -1), as [line, info]. Items
 * further in belong to lists of their own; an empty line, or anything else as far out, ends the list. */
function* listItems(doc, n, of, step = 1) {
  for (let m = n; m >= 1 && m <= doc.lines; m += step) {
    const line = doc.line(m), info = parseLine(line.text);
    if (!line.text.trim() || info.columns < of.columns) return;
    if (info.columns > of.columns) continue;
    if (info.kind != "number" || info.style != of.style) return;
    yield [line, info];
  }
}
/** The change that gives an item another number. */
function numbered(line, info, number) {
  const from = line.from + info.markFrom;
  return { from, to: from + numberMarker(info.number, info.style).length, insert: numberMarker(number, info.style) };
}

/** After an item numbered `inserted` was put under `line`: the later items that counted on from there move up by one. */
function renumber(state, line, info, inserted) {
  const changes = [];
  for (const [next, other] of listItems(state.doc, line.number + 1, info)) {
    if (other.number != inserted++) break;
    changes.push(numbered(next, other, inserted));
  }
  return changes;
}

/** The numbered list that the item on line `n` is in: its first line, number, indentation and style, and whether its
 * numbers go up by one. null if line `n` isn't a numbered item. */
function listAt(doc, n) {
  const info = parseLine(doc.line(n).text);
  if (info.kind != "number") return null;
  let start = n;
  for (const [line] of listItems(doc, n - 1, info, -1)) start = line.number;
  const numbers = [...listItems(doc, start, info)].map(([, item]) => item.number);
  return { start, number: numbers[0], columns: info.columns, style: info.style, sequential: numbers.every((x, i) => x == numbers[0] + i) };
}

/** Changes that number the list starting on line `n` from `list.number` on, one by one. */
function numberFrom(doc, n, list) {
  let { number } = list;
  const changes = [];
  for (const [line, info] of listItems(doc, n, list)) {
    if (info.number != number) changes.push(numbered(line, info, number));
    number++;
  }
  return changes;
}

/** When items are deleted from a numbered list, the ones after them move up: 1, 3, 4 becomes 1, 2, 3. Only lists
 * that counted up by one are changed, so numbers someone chose stay; and only when lines go, not while typing. */
export const renumberLists = EditorState.transactionFilter.of((tr) => {
  if (!tr.docChanged || tr.newDoc.lines >= tr.startState.doc.lines || !["delete", "input", "move"].some((e) => tr.isUserEvent(e))) return tr;
  const old = tr.startState.doc, doc = tr.newDoc, seen = new Set(), changes = [];
  tr.changes.iterChangedRanges((fromA, toA) => {
    for (const pos of [fromA, toA]) {
      const list = listAt(old, old.lineAt(pos).number);
      if (!list || !list.sequential || seen.has(list.start)) continue;
      seen.add(list.start);
      // Where the list starts now: its first item, or the item after it if that one was deleted.
      const at = doc.lineAt(tr.changes.mapPos(old.line(list.start).from, 1)), p = parseLine(at.text);
      if (p.kind != "number" || p.style != list.style || p.columns != list.columns) continue;
      for (const c of numberFrom(doc, at.number, list)) if (!changes.some((d) => d.from == c.from)) changes.push(c);
    }
  });
  return changes.length ? [tr, { changes, sequential: true }] : tr;
});

/** Whether a line of Ruby starts something that a later `end` closes. */
const opensRuby = (line) => !/\bend\b/.test(line) && (/^\s*(def|class|module|if|unless|while|until|for|case|begin|else|elsif|when|in|rescue|ensure)\b/.test(line) || /\bdo\s*(\|[^|]*\|)?\s*$/.test(line));

/** The same for Julia. The end in a[2:end] closes nothing. */
const opensJulia = (line) => {
  const code = line.replace(/#.*$/, "").replace(/\[[^\]]*\]/g, "");
  return !/\bend\b/.test(code) && (/^\s*(@?\w+\s+)?(function|macro|(mutable\s+)?struct|if|for|while|let|begin|try|quote)\b/.test(code) || /^\s*(else|elseif|catch|finally)\b/.test(code) || /(\bdo\b[^;]*|=\s*(begin|let|if|try)\b.*)$/.test(code));
};
/** Whether what a line of OCaml starts goes on, further in, on the next line. */
const opensOCaml = (line) => /(=|->|\b(then|else|do|begin|struct|sig|object|try|function))\s*(\(\*.*\*\)\s*)?$/.test(line);

export function smartEnter(tab) {
  return (view) => {
    const { state } = view, { main } = state.selection;
    if (state.selection.ranges.length > 1) return false;
    const line = state.doc.lineAt(main.from), before = line.text.slice(0, main.from - line.from), after = line.text.slice(main.from - line.from);
    const put = (insert, cursor = insert.length, more = []) => {
      view.dispatch({ changes: [{ from: main.from, to: main.to, insert }, ...more], selection: { anchor: main.from + cursor }, scrollIntoView: true, userEvent: "input" });
      return true;
    };

    const code = codeAt(state, main.from);
    if (code) {
      const indent = /^\s*/.exec(before)[0], unit = " ".repeat(tab());
      const info = state.sliceDoc(code.from, code.from + 20), python = /^[`~]+\s*(python|py)/i.test(info), ruby = /^[`~]+\s*(ruby|rb)\b/i.test(info), id = runnable(/^[`~]+(.*)/.exec(info)?.[1])?.id;
      const opens = /[{([]\s*$/.test(before) || (python && /:\s*(#.*)?$/.test(before)) || (ruby && opensRuby(before)) || (id == "julia" && opensJulia(before)) || (id == "ocaml" && opensOCaml(before));
      if (opens && /^\s*[})\]]/.test(after)) return put(`\n${indent}${unit}\n${indent}`, 1 + indent.length + unit.length);
      return put(`\n${indent}${opens ? unit : ""}`);
    }

    // Return after ```python or $$ closes the block.
    const fence = /^(\s*)(`{3,}|~{3,})[^`]*$/.exec(line.text);
    if (fence && !after.trim()) {
      const node = fenceAt(state, line.from);
      if (node && node.from >= line.from && node.from <= line.to) {
        const { closed, code: body } = readFence(node, (a, b) => state.sliceDoc(a, b));
        if (!closed || (body && /^\s*(`{3,}|~{3,})\w/m.test(body))) return put(`\n${fence[1]}\n${fence[1]}${fence[2]}`, 1 + fence[1].length);
      }
      return put(`\n${fence[1]}`);
    }
    if (/^\s*\$\$\s*$/.test(line.text) && !after.trim()) {
      let inside = false;
      syntaxTree(state).iterate({ from: line.from, to: line.to, enter(n) { if (n.name == "BlockMath") inside = true; } });
      if (!inside) return put("\n\n$$", 1);
    }

    const info = parseLine(line.text), empty = info.kind && info.kind != "heading" && !line.text.slice(info.markTo).trim() && main.empty;
    // Before an item's symbols, Return pushes the item down, unless it is empty: then it is ended as below.
    if (main.from - line.from < info.markTo && info.kind && !empty) return false;
    if (info.kind == "heading") return put("\n");
    if (info.kind == "quote") {
      if (empty) { view.dispatch({ changes: { from: line.from, to: line.to }, userEvent: "input" }); return true; }
      return put("\n" + line.text.slice(0, info.markTo));
    }
    if (info.kind) {
      if (empty) {
        // Return on an empty item steps out one level, then ends the list.
        if (info.level) return indentLines(-1)(view);
        view.dispatch({ changes: { from: line.from, to: line.to }, userEvent: "input" });
        return true;
      }
      const indent = line.text.slice(0, info.indent), mark = line.text.slice(info.markFrom, info.markTo);
      if (info.kind == "number") {
        const gap = /\s+$/.exec(mark)?.[0] || " ";
        return put(`\n${indent}${numberMarker(info.number + 1, info.style)}${gap}`, undefined, renumber(state, line, info, info.number + 1));
      }
      return put("\n" + indent + (info.kind == "check" ? mark.replace(/\[[xX]\]/, info.bullet ? "[ ]" : "[-]") : mark));
    }
    return put("\n" + line.text.slice(0, Math.min(info.indent, before.length)));
  };
}

// MARK: Tab and Delete

const indentLines = (by) => (view) => {
  const { state } = view, changes = [];
  for (const line of selectedLines(state)) {
    if (by > 0) { if (line.length || state.selection.main.empty) changes.push({ from: line.from, insert: " ".repeat(INDENT) }); }
    else { const m = new RegExp(`^(\\t| {1,${INDENT}})`).exec(line.text); if (m) changes.push({ from: line.from, to: line.from + m[0].length }); }
  }
  if (!changes.length) return true;
  const set = state.changes(changes);
  view.dispatch({ changes: set, selection: state.selection.map(set, 1), userEvent: by > 0 ? "input.indent" : "delete.dedent" });
  return true;
};

export const smartTab = (tab, back) => (view) => {
  const { state } = view, { main } = state.selection, line = state.doc.lineAt(main.from);
  if (codeAt(state, main.from)) {
    const width = tab();
    if (main.empty && !back) {
      const column = main.from - line.from;
      view.dispatch(state.replaceSelection(" ".repeat(width - (column % width))), { userEvent: "input.indent" });
      return true;
    }
    const changes = [];
    for (const l of selectedLines(state)) {
      if (!codeAt(state, l.from)) continue;
      const have = /^ */.exec(l.text)[0].length;
      if (back) { const cut = l.text[0] == "\t" ? 1 : have && (have % width || width); if (cut) changes.push({ from: l.from, to: l.from + cut }); }
      else if (l.length) changes.push({ from: l.from, insert: " ".repeat(width - (have % width)) });
    }
    const set = state.changes(changes);
    view.dispatch({ changes: set, selection: state.selection.map(set, 1), userEvent: "input.indent" });
    return true;
  }
  if (back) return indentLines(-1)(view);
  if (!main.empty || parseLine(line.text).kind || main.from - line.from <= parseLine(line.text).indent) return indentLines(1)(view);
  view.dispatch(state.replaceSelection(" ".repeat(INDENT)), { userEvent: "input.indent" });
  return true;
};

/** Delete right after a list marker removes the marker; in code it removes one level of indentation. */
export const smartBackspace = (tab) => (view) => {
  const { state } = view, { main } = state.selection;
  if (!main.empty) return false;
  const line = state.doc.lineAt(main.from), column = main.from - line.from, before = line.text.slice(0, column);
  if (codeAt(state, main.from)) {
    if (!before || /[^ ]/.test(before)) return false;
    const cut = column % tab() || tab();
    view.dispatch({ changes: { from: main.from - cut, to: main.from }, userEvent: "delete.backward" });
    return true;
  }
  const info = parseLine(line.text);
  if (info.kind && column == info.markTo) {
    view.dispatch({ changes: { from: line.from + info.markFrom, to: main.from }, userEvent: "delete.backward" });
    return true;
  }
  if (before && !before.trim()) return indentLines(-1)(view);
  return false;
};
