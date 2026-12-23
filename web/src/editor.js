// Sets up the editor page and the `memo` object the Mac app talks to.
import { EditorState, Compartment, Prec, Annotation, Transaction, EditorSelection } from "@codemirror/state";
import { EditorView, Decoration, keymap, placeholder, dropCursor } from "@codemirror/view";
import { syntaxHighlighting, indentUnit, bracketMatching, syntaxTree, ensureSyntaxTree } from "@codemirror/language";
import { classHighlighter } from "@lezer/highlight";
import { history, isolateHistory, defaultKeymap, historyKeymap, undo, redo, selectAll, insertNewlineAndIndent } from "@codemirror/commands";
import { autocompletion, completionKeymap } from "@codemirror/autocomplete";
import { memoMarkdown, readFence, readTag, dedent, runnable, known, embedded, counts } from "./syntax.js";
import { preview, blocksIn, placeCell, dropCell, cellPlaces, commitCell, showLine, showHeading, usesHere, codeLook, ownEquations } from "./preview.js";
import { codeScroll } from "./codescroll.js";
import { HIGHLIGHTS, dotOf, opensHighlight, highlightClass } from "./highlight.js";
import { findPlace, resolveLink, headingsOf, headingText, headingKey } from "./links.js";
import { cells, newCellId, resetCell, applyEvent, sessionCSS, restylePages, outputHTML, setFrameTheme } from "./output.js";
import { context, setNotes, redraw } from "./context.js";
import { renderNote } from "./render.js";
import { compareNotes } from "./compare.js";
import { unfinishedMath, renderMath } from "./math.js";
import { closers, closersAt, typePair, deletePair, wrapSelection } from "./pairs.js";
import { autoMath, mathBefore } from "./automath.js";
import { replaced, replacementBefore, setReplacements } from "./replace.js";
import { folds, foldHere, foldAll } from "./folds.js";
import { linkedHeadings, setLinked, setViewed, placeOf, fillPages } from "./documents.js";
import { findBar, openFind, foundInPDF, findAgain } from "./find.js";
import { embedHTML, focusWhenShown, leaveBlock } from "./embed.js";
import { pictures, setDrawers, resetPictures, setPicturesOn, pictureSaved } from "./pictures.js";
import { graphPicture, setGraphTyping } from "./graph.js";
import { diagramPicture } from "./diagram-model.js";
import { termsOf, readDefinitions } from "./uses.js";
import { definitionAt, defining } from "./terms.js";
import { makeCard } from "./card.js";
import { makePanel } from "./panel.js";
import { makeOutline } from "./outline.js";
import { labelKey, freshLabel } from "./equations.js";
import { send } from "./bridge.js";
import { smallestChange } from "./text.js";
import { webImages, listen, imageSaved, imageRefreshed, imageChanged } from "./webimages.js";
import * as command from "./commands.js";

const $ = (id) => document.getElementById(id);
const external = Annotation.define();
const tabSize = new Compartment();
let tab = 4;
/** Settings → Code: what a new code block is written in. */
let codeLanguage = "python";
/** The color that was last chosen, which the button and the shortcut use. */
let highlightColor = "yellow";
let view;

// MARK: typing

const inCode = (state, pos) => !!command.codeAt(state, pos);
/** null in text; "math" in an equation; in a code block, the language's id ("" if it isn't one Memo knows). */
function languageAt(state, pos) {
  const node = command.codeAt(state, pos), line = state.doc.lineAt(pos);
  if (!node) {
    for (let n = syntaxTree(state).resolveInner(pos, -1); n; n = n.parent) if (n.name == "BlockMath" && line.from > n.from) return "math";
    return unfinishedMath(line.text.slice(0, pos - line.from)) >= 0 ? "math" : null;
  }
  return known(readFence(node, (a, b) => state.sliceDoc(a, b)).info)?.id ?? "";
}

/** Settings → Editor: whether brackets close themselves, spelling is checked, and typed math becomes equations. */
let pairing = true, spelling = true, findingMath = false;
const spellcheck = new Compartment();
const spellAttributes = () => EditorView.contentAttributes.of({ spellcheck: String(spelling), autocorrect: "off", autocapitalize: "off" });

/** WebKit keeps the marks under misspelled words when checking is turned off. They belong to the text on the page, so put it in again. */
function clearSpellingMarks() {
  const chosen = document.getSelection(), { anchorNode, anchorOffset, focusNode, focusOffset } = chosen;
  const inside = anchorNode && view.contentDOM.contains(anchorNode);
  view.observer.ignore(() => {
    const walk = document.createTreeWalker(view.contentDOM, NodeFilter.SHOW_TEXT);
    while (walk.nextNode()) { const node = walk.currentNode, text = node.data; node.data = ""; node.data = text; }
    if (inside) chosen.setBaseAndExtent(anchorNode, anchorOffset, focusNode, focusOffset);
  });
}

const textInput = Prec.highest(EditorView.inputHandler.of((v, from, to, text) => {
  if (v.composing || [...text].length != 1) return false;
  const language = languageAt(v.state, from);
  const spec = wrapSelection(v.state, from, to, text, language, pairing) || (pairing && typePair(v.state, from, to, text, language));
  const one = from == to && v.state.selection.ranges.length == 1, replacement = one && replacementBefore(v.state, from, text);
  if (spec) v.dispatch({ ...spec, scrollIntoView: true });
  else if (replacement || (one && text == " " && findingMath && mathBefore(v.state, from))) {
    v.dispatch({ changes: { from, insert: text }, selection: { anchor: from + text.length }, scrollIntoView: true, userEvent: "input.type" });
  } else return false;
  const end = from + replace(v, replacement);
  if (text == " ") convertBefore(v, end);
  return true;
}));
/** Makes the replacement that the last key completed, if there is one. Returns how much longer the text got. */
function replace(v, found) {
  if (!found) return 0;
  const { from, to, insert } = found.changes;
  if (v.state.sliceDoc(from, to) != found.typed) return 0; // Return or a bracket changed more than was typed
  const { typed, ...spec } = found;
  v.dispatch(spec);
  return insert.length - typed.length;
}
/** A step of its own, so that one ⌘Z brings back what was typed. */
function convertBefore(v, end) {
  const spec = findingMath && mathBefore(v.state, end);
  if (spec) v.dispatch(spec);
}
const enter = command.smartEnter(() => tab);
function enterWithMath(v) {
  const { main } = v.state.selection, line = v.state.doc.lineAt(main.from).text;
  const one = main.empty && v.state.selection.ranges.length == 1, replacement = one && replacementBefore(v.state, main.from, "\n");
  if (!one || !(findingMath || replacement)) return enter(v);
  const lines = v.state.doc.lines;
  if (!enter(v)) insertNewlineAndIndent(v);
  // Only when Return made a new line after what was typed: not when it ended an empty list item, which takes text away.
  if (v.state.doc.lines <= lines || main.from > v.state.doc.length) return true;
  if (v.state.doc.lineAt(main.from).text == line.slice(0, main.from - v.state.doc.lineAt(main.from).from)) convertBefore(v, main.from + replace(v, replacement));
  return true;
}
const backspacePair = (v) => {
  const spec = pairing && deletePair(v.state);
  if (!spec) return false;
  v.dispatch(spec);
  return true;
};

function noteLinks(ctx) {
  if (inCode(ctx.state, ctx.pos)) return null;
  const typed = ctx.matchBefore(/\[\[?[^[\]\n]*$/);
  if (!typed) return null;
  const open = typed.text.startsWith("[[") ? 2 : 1;
  const close = "]".repeat(open), from = typed.from + open;
  const headings = headingNames(ctx.state, typed.text.slice(open), from, close);
  if (headings) return headings;
  if (open == 1 && !/[\p{L}]/u.test(typed.text)) return null;
  return {
    from,
    options: context.index.notes.filter((n) => n != context.path).map((path) => {
      const cut = path.lastIndexOf("/");
      return {
        label: path.slice(cut + 1), detail: cut < 0 ? "" : path.slice(0, cut), type: "note",
        apply: finishLink(path, close),
      };
    }),
    validFor: /^[^[\]\n#]*$/,
  };
}
const finishLink = (text, close) => (v, _c, from, to) => {
  const has = v.state.sliceDoc(to, to + close.length) == close;
  v.dispatch({ changes: { from, to, insert: text + (has ? "" : close) }, selection: { anchor: from + text.length + close.length } });
};

/** After [Note# or [#, that note's headings and equations. `typed` is what follows the bracket, and `start` where that is. */
function headingNames(state, typed, start, close) {
  // The x stands for the heading, so that a note is found before any of it is typed.
  const own = typed[0] == "#", place = own ? { target: context.path, heading: typed.slice(1) + "x" } : findPlace(typed + "x", context.folder, context.index);
  if (!place?.heading) return null;
  const from = start + typed.length + 1 - place.heading.length;
  const list = (headings, equations) => {
    const names = new Map(); // a link goes to the first of several with one name
    for (const text of headings) { const name = headingText(text), key = headingKey(name); if (key && !names.has(key)) names.set(key, name); }
    if (!names.size && !equations.length) return null;
    // Under a title each when there are both, headings first.
    const section = (name, rank) => (names.size && equations.length ? { section: { name, rank } } : {});
    return { from, options: [
      ...[...names.values()].map((name, i) => ({ label: name, boost: -i / 100, type: "heading", apply: finishLink(name, close), ...section("Headings", 0) })),
      ...equations.map((e, i) => ({ ...e, boost: -i / 100, type: "equation", ...section("Equations", 1) })),
    ], validFor: /^[^[\]\n]*$/ };
  };
  if (place.target == context.path) return list(headingsOf(state.doc.toString()).map((h) => h.text), ownEquations(state.doc).list.flatMap((eq) => eq.rows).map((row) => equationOption(row, close)));
  return askHeadings(place.target).then(({ headings, labels }) => list(headings, labels.map((label) => ({ label, apply: finishLink(label, close) }))));
}
/** One of the note's equations, to refer to. If it has no label yet, choosing it gives it one. */
function equationOption(row, close) {
  const [label] = row.labels;
  return { label: label || "equation", detail: row.number || "", tex: row.tex, unnamed: !label, apply: label ? finishLink(label, close) : (v, _option, from, to) => {
    const { labels } = ownEquations(v.state.doc), headings = new Set(headingsOf(v.state.doc.toString()).map((h) => headingKey(h.text)));
    const name = freshLabel((n) => labels.has(labelKey(n)) || headings.has(headingKey(n)));
    const changes = v.state.changes([{ from: row.at, insert: ` \\label{${name}}` }, { from, to, insert: name + (v.state.sliceDoc(to, to + close.length) == close ? "" : close) }]);
    v.dispatch({ changes, selection: { anchor: changes.mapPos(from, -1) + name.length + close.length }, userEvent: "input.complete" });
  } };
}
/** An equation in that list, as it looks. */
function equationPicture({ tex }) {
  if (!tex) return null;
  const span = document.createElement("span");
  span.className = "equation-picture";
  span.innerHTML = renderMath(tex, true);
  return span;
}
/** The app reads another note's headings and labels. */
const asked = new Map();
function askHeadings(path) {
  asked.get(path)?.({ headings: [], labels: [] });
  return new Promise((done) => { asked.set(path, done); send("headings", { path }); });
}

/** After # and a letter, the tags in use. Not once what is typed is one of them, so that Return makes a new line. */
function tagNames(ctx) {
  const typed = ctx.matchBefore(/(?:^|[^[])#[^\s#]*$/);
  if (!typed || languageAt(ctx.state, ctx.pos) != null) return null;
  const at = typed.text.indexOf("#"), text = typed.text.slice(at), tag = readTag(text, typed.text.slice(0, at)), same = (a, b) => a.toLowerCase() == b.toLowerCase();
  if (!tag || !(text.length == tag.length + 1 || text == "#" + tag + "/") || context.tags.some((t) => same("#" + t, text))) return null;
  return { from: typed.from + at, options: context.tags.map((t) => ({ label: "#" + t, type: "tag" })) };
}

/** After an == that starts a highlight, its colors. Typing on leaves it yellow. */
function highlightColors(ctx) {
  const line = ctx.state.doc.lineAt(ctx.pos), before = line.text.slice(0, ctx.pos - line.from);
  if (!before.endsWith("==") || !opensHighlight(before) || ctx.state.sliceDoc(ctx.pos, ctx.pos + 1) == "=" || languageAt(ctx.state, ctx.pos) != null) return null;
  const apply = (id) => (v, _option, from, to) => {
    const dot = dotOf(id), at = from + dot.length, close = pairing && /^(?:$|[\s.,;:!?)\]}"'|])/.test(v.state.sliceDoc(to, to + 1));
    v.dispatch({ changes: { from, to, insert: dot + (close ? "==" : "") }, selection: { anchor: at }, effects: close ? closersAt([at, at + 1]) : [], userEvent: "input.complete" });
  };
  return { from: ctx.pos, filter: false, options: HIGHLIGHTS.map((h) => ({ label: h.label, type: "highlight", color: h.id, apply: apply(h.id) })) };
}

/** A color in that list, as it will look. */
function colorBlock({ color }) {
  if (!color) return null;
  const block = document.createElement("span");
  block.className = highlightClass(color) + " hl-block";
  return block;
}

/** Down at the end of a note that finishes with a table, code or math adds a line to write on. */
function downPastEnd(v) {
  const { state } = v, { main } = state.selection;
  if (!main.empty || state.doc.lineAt(main.head).number != state.doc.lines || !endsInBlock(state)) return false;
  v.dispatch({ changes: { from: state.doc.length, insert: "\n" }, selection: { anchor: state.doc.length + 1 }, scrollIntoView: true, userEvent: "input" });
  return true;
}
const endsInBlock = (state) => state.doc.length > 0 && blocksIn(state, Math.max(0, state.doc.length - 1)).some((n) => n.to >= state.doc.length);

// MARK: definitions

/** The equation around [from, to] in the text, with where its LaTeX starts, or null. */
function equationAt(state, from, to) {
  for (const side of [1, -1]) for (let n = syntaxTree(state).resolveInner(from, side); n; n = n.parent) {
    if (n.name != "InlineMath" && n.name != "BlockMath") continue;
    if (to > n.to) return null;
    const source = state.sliceDoc(n.from, n.to), width = source.startsWith("$$") ? 2 : 1;
    return { node: n, start: n.from + width, tex: source.slice(width, -width) };
  }
  return null;
}
/** The term at the cursor or in the selection, as {id, from}, or null. */
function termHere(state) {
  const { from, to } = state.selection.main, line = state.doc.lineAt(from), a = from - line.from, b = to - line.from;
  const word = usesHere(state.doc).get(line.number)?.words.find((w) => a >= w.from && b <= w.to);
  if (word) return { id: word.id, from: line.from + word.from };
  const math = equationAt(state, from, to);
  if (!math) return null;
  const { parts, whole } = termsOf(state.doc).inMath(math.tex), all = from <= math.start && to >= math.start + math.tex.length;
  const part = all ? null : parts.find((p) => from >= math.start + p.from && to <= math.start + p.to);
  const id = part?.id || (from == to || all ? whole || (parts.length == 1 && parts[0].id) : 0);
  return id ? { id, from: part ? math.start + part.from : math.node.from } : null;
}
/** Shows what the term at the cursor means. If it has no meaning yet, starts a definition of it below the paragraph. */
function definition(v) {
  const { state } = v, { doc } = state, { main } = state.selection, line = doc.lineAt(main.from);
  if (command.fenceAt(state, main.from)) return false;
  const head = definitionAt(line.text);
  if (head && main.to <= line.from + head.at + 2) { v.dispatch({ selection: { anchor: line.from + head.body } }); return true; }
  const term = termHere(state);
  if (term) {
    v.dispatch({ effects: EditorView.scrollIntoView(term.from, { y: "nearest", yMargin: 40 }) });
    v.requestMeasure({ read: () => v.coordsAtPos(term.from, 1), write: (rect) => { if (rect) card.open(term.id, rect); } });
    return true;
  }
  const math = equationAt(state, main.from, main.to), word = main.empty && !math ? state.wordAt(main.head) : main;
  let name = math ? (main.empty ? math.tex : state.sliceDoc(main.from, main.to).replace(/^\$+|\$+$/g, "")) : word ? state.sliceDoc(word.from, word.to) : "";
  name = name.trim();
  if (/\n|::/.test(name)) name = "";
  if (name) name = math ? `$${name}$` : name[0].toUpperCase() + name.slice(1);
  // Below everything that goes with this line: a definition takes in what is indented or drawn right under it.
  const blocks = blocksIn(state);
  let last = line.number;
  while (last < doc.lines) {
    const block = blocks.find((b) => b.from <= doc.line(last).to && b.to > doc.line(last).to);
    if (block) last = doc.lineAt(block.to).number;
    else if (doc.line(last + 1).text.trim() && !/^#{1,6}[ \t]/.test(doc.line(last + 1).text)) last++;
    else break;
  }
  const at = doc.line(last), text = (at.length ? "\n" : "") + name + ":: ";
  v.dispatch({ changes: { from: at.to, insert: text }, selection: { anchor: at.to + text.length - (name ? 0 : 3) }, userEvent: "input.format", scrollIntoView: true });
  v.focus();
  return true;
}

// MARK: running code

const slice = (a, b) => view.state.sliceDoc(a, b);
const USES_INPUT = /\bcin\b|\bscanf\s*\(|\bgetline\s*\(|\bgetchar\s*\(|\bfgets\s*\(|System\.in\b|IO\.readln|\breadline\s*\(|\breadLines\s*\(|\bscan\s*\(|process\.stdin|\breadLine\s*\(|\$stdin\b|\bSTDIN\b|\bread_(?:line|int|float)|\bScanf\b/;

/** `all`: with the note's other blocks, where one whose language is missing is passed over. */
function run(node, all = false) {
  const fence = readFence(node, slice), language = runnable(fence.info);
  if (!language) return false;
  const code = dedent(fence.code, node.from - view.state.doc.lineAt(node.from).from);
  const place = view.state.field(cellPlaces).find((p) => p.pos == node.from);
  const before = place && cells.get(place.id);
  if (before && (before.status == "queued" || before.status == "running")) return false;
  const id = place?.id || newCellId();
  const cell = resetCell(id, language.id, USES_INPUT.test(code));
  if (language.id == "html") {
    cell.items = [{ type: "html", html: code, rev: 0, live: true }];
    cell.status = "done";
    send("activity");
  } else if (language.id == "css") {
    sessionCSS.set(id, code);
    cell.items = [{ type: "text", stream: "result", rev: 0, text: restylePages() ? "Styles added to this note's HTML blocks." : "Styles saved. HTML blocks you run in this note will use them." }];
    cell.status = "done";
    send("activity");
  } else send("run", { cell: id, lang: language.id, code, all });
  view.dispatch({ effects: [placeCell.of({ id, pos: node.from }), redraw.of(null)] });
  return true;
}

/** Whether the note has a block that runs, for the code menu at the bottom of the window. */
const coded = new WeakMap();
function hasCode(doc) {
  if (!coded.has(doc)) coded.set(doc, /^\s*(`{3,}|~{3,})/m.test(doc.toString()) && runnableBlocks().length > 0);
  return coded.get(doc);
}
const runnableBlocks = () => blocksIn(view.state).filter((n) => n.name == "FencedCode" && runnable(readFence(n, slice).info));

function runHere(advance) {
  const pos = view.state.selection.main.head, node = command.fenceAt(view.state, pos);
  if (!node) return false;
  if (embedded(readFence(node, slice).info)) { leaveBlock(view, node); return true; } // always live: there is only its text to leave
  if (!runnable(readFence(node, slice).info)) return false;
  runOne(node);
  if (advance) {
    const next = runnableBlocks().find((n) => n.from > node.from);
    if (next) view.dispatch({ selection: { anchor: view.state.doc.lineAt(next.from).to + 1 }, scrollIntoView: true });
    else leaveBlock(view, node);
  }
  return true;
}

/** Running a block by itself also makes its language the last used. */
function runOne(node) {
  if (run(node)) send("language", { text: runnable(readFence(node, slice).info).id });
}

function runAll() {
  for (const node of runnableBlocks()) run(node, true);
  return true;
}

// MARK: note ↔ app

let changeTimer = 0, statTimer = 0, dirty = false, lastActivity = 0;
function activity() {
  if (Date.now() - lastActivity < 10_000) return;
  lastActivity = Date.now();
  send("activity");
}
function sendText() {
  clearTimeout(changeTimer);
  if (!dirty) return;
  dirty = false;
  send("change", { text: view.state.doc.toString() });
}
function sendStats() {
  clearTimeout(statTimer);
  const { state } = view;
  const selected = state.selection.ranges.map((r) => state.sliceDoc(r.from, r.to)).join("\n");
  send("stats", { ...counts(state.doc.toString()), selected: selected.trim() ? counts(selected) : null, code: hasCode(state.doc) });
}

const watch = EditorView.updateListener.of((update) => {
  if (update.docChanged && !update.transactions.every((tr) => tr.annotation(external))) {
    if (!dirty) { dirty = true; send("dirty"); }
    clearTimeout(changeTimer);
    changeTimer = setTimeout(sendText, 300);
    activity();
  }
  if (update.docChanged || update.selectionSet) {
    clearTimeout(statTimer);
    statTimer = setTimeout(sendStats, 120);
  }
});

const keys = [
  { key: "Enter", run: enterWithMath },
  { key: "Shift-Enter", run: () => runHere(true) },
  { key: "Mod-Enter", run: () => runHere(false) },
  { key: "Tab", run: command.smartTab(() => tab, false), shift: command.smartTab(() => tab, true) },
  { key: "Backspace", run: backspacePair },
  { key: "Backspace", run: command.smartBackspace(() => tab) },
  { key: "ArrowDown", run: downPastEnd },
];
// Combinations Memo's own menu uses (or may be given) must not also do something in the editor.
const standard = defaultKeymap.filter((k) => !["Mod-i", "Mod-Enter", "Mod-[", "Mod-]", "Mod-Alt-\\", "Ctrl-m", "Shift-Alt-m"].includes(k.key));

function makeState(text) {
  return EditorState.create({
    doc: text,
    extensions: [
      tabSize.of([indentUnit.of(" ".repeat(tab)), EditorState.tabSize.of(tab)]),
      history(),
      textInput,
      closers,
      command.renumberLists,
      autoMath,
      replaced,
      autocompletion({ override: [noteLinks, tagNames, highlightColors], icons: false, addToOptions: [{ position: 20, render: colorBlock }, { position: 21, render: equationPicture }], optionClass: (o) => (o.unnamed ? "unnamed" : "") }),
      codeScroll,
      keymap.of([...completionKeymap, ...keys, ...historyKeymap, ...standard]),
      memoMarkdown,
      syntaxHighlighting(classHighlighter),
      bracketMatching({ brackets: "()[]{}", renderMatch: (m, s) => (inCode(s, m.start.from) ? [matchMark.range(m.start.from, m.start.to), ...(m.end ? [matchMark.range(m.end.from, m.end.to)] : [])] : []) }),
      preview,
      linkedHeadings,
      findBar,
      dropCursor(),
      placeholder("Start writing…"),
      EditorView.lineWrapping,
      spellcheck.of(spellAttributes()),
      EditorView.domEventHandlers({ paste: onPaste, keydown: () => { activity(); } }),
      watch,
      EditorView.updateListener.of((update) => { if (update.docChanged) { panel.soon(); outline.changed(); } else if (update.selectionSet) outline.follow(); }),
      pictures,
      webImages,
    ],
  });
}
const matchMark = Decoration.mark({ class: "cm-matchingBracket" });

function onPaste(event) {
  const types = [...(event.clipboardData?.types || [])];
  const text = event.clipboardData?.getData("text/plain") || "";
  // Text wins (Word and Excel also put a picture on the clipboard); a lone web address is a copied image.
  const picture = types.includes("Files") || types.some((t) => t.startsWith("image/"));
  if (picture && (!text.trim() || /^\S+$/.test(text.trim()) || types.includes("Files") && !types.includes("text/html") && !types.includes("text/rtf"))) {
    event.preventDefault();
    send("pasteImage", { text });
    return true;
  }
  return false;
}

// The page around the editor: title, dates, and results' buttons.
function setupPage() {
  const title = $("title");
  let original = "";
  title.addEventListener("focus", () => { original = title.textContent; });
  title.addEventListener("keydown", (e) => {
    if (e.key == "Enter" || e.key == "Tab" || e.key == "ArrowDown") { e.preventDefault(); title.blur(); view.focus(); view.dispatch({ selection: { anchor: 0 } }); }
    if (e.key == "Escape") { title.textContent = original; title.blur(); }
  });
  title.addEventListener("blur", () => {
    const name = title.textContent.replace(/\s+/g, " ").trim();
    if (!name || name == original) title.textContent = original;
    else send("rename", { title: name });
  });
  const editor = $("editor");
  listen(editor);
  editor.addEventListener("memo-run", (e) => { const node = command.fenceAt(view.state, e.detail); if (node) runOne(node); });
  editor.addEventListener("memo-language", (e) => send("language", { text: e.detail }));
  editor.addEventListener("memo-stop", (e) => {
    const node = command.fenceAt(view.state, e.detail), place = node && view.state.field(cellPlaces).find((p) => p.pos == node.from);
    if (place) send("stop", { cell: place.id });
  });
  editor.addEventListener("memo-clear", (e) => {
    cells.delete(e.detail);
    if (sessionCSS.delete(e.detail)) restylePages();
    view.dispatch({ effects: [dropCell.of(e.detail), redraw.of(null)] });
  });
  editor.addEventListener("memo-output", () => view.dispatch({ effects: redraw.of(null) }));
  editor.addEventListener("memo-resize", () => view.requestMeasure());
  // Copying out of a result copies what is selected there, not the note's own selection.
  document.addEventListener("copy", (e) => {
    const at = getSelection().anchorNode, inOutput = (at?.nodeType == 1 ? at : at?.parentElement)?.closest?.(".memo-output");
    if (!inOutput) return;
    e.clipboardData.setData("text/plain", getSelection().toString());
    e.preventDefault();
    e.stopImmediatePropagation();
  }, true);
  document.addEventListener("mousedown", (e) => {
    activity();
    // Beside or below the page, but not on the scroll bar at its edge.
    if (e.target.id != "below" && (e.target.id != "scroll" || e.clientX > e.target.getBoundingClientRect().right - 16)) return;
    e.preventDefault();
    const { doc } = view.state;
    if (endsInBlock(view.state)) view.dispatch({ changes: { from: doc.length, insert: "\n" }, selection: { anchor: doc.length + 1 }, userEvent: "input" });
    else view.dispatch({ selection: { anchor: doc.length } });
    view.focus();
  });
}

const typingElsewhere = () => {
  const el = document.activeElement;
  return el && el != document.body && el != view.contentDOM && (el.isContentEditable || /^(INPUT|TEXTAREA)$/.test(el.tagName));
};

/** Adds a graph or diagram and gives it the keyboard. */
const insertEmbed = (kind) => (v) => {
  const { doc, selection } = v.state, line = doc.lineAt(selection.main.head), start = line.length ? line.to + 1 : line.from;
  const text = "```" + kind + "\n```";
  focusWhenShown(start);
  command.insertBlock(v, text, text.length + 1);
  return true;
};

const COMMANDS = {
  bold: command.wrapWith("**"), italic: command.wrapWith("*"), underline: command.wrapWith("__"),
  highlight: (v) => command.highlight(v, highlightColor, true), strike: command.wrapWith("~~"), code: command.wrapWith("`"),
  math: command.insertMath, link: command.wrapWith("[", "]"),
  heading1: command.heading(1), heading2: command.heading(2), heading3: command.heading(3), body: command.heading(0),
  bullets: command.list("bullet"), numbers: command.list("number"), checkbox: command.list("check"), quote: command.quote,
  fold: foldHere, foldAll,
  table: command.insertTable, codeBlock: (v) => command.insertCode(codeLanguage)(v), terminal: command.insertCode("terminal"), graph: insertEmbed("graph"), diagram: insertEmbed("diagram"), definition,
  runBlock: () => runHere(false), runAll,
  find: (v) => openFind(v),
  undo, redo, selectAll,
};
for (const id of [...HIGHLIGHTS.map((h) => h.id), "none"]) COMMANDS["highlight-" + id] = (v) => command.highlight(v, id);

/** A graph or diagram as a picture, for pages that only show the note. */
const figure = (fence, code) => { const kind = embedded(fence.info); return kind && code.trim() ? embedHTML(kind.id, code) : null; };

/** Replaces the text with the smallest change, so the cursor and results stay where they are. */
function replaceText(text, annotations = [external.of(true), Transaction.addToHistory.of(true)]) {
  const now = view.state.doc.toString();
  if (now != text) view.dispatch({ changes: smallestChange(now, text), annotations });
}

window.memo = {
  /** Opens a note in this page. */
  load({ text, title, path, folder, notes, tags, definitions, created, modified, focus, pictures: known }) {
    context.path = path; context.folder = folder; context.tags = tags;
    context.definitions = readDefinitions(definitions);
    resetPictures(known);
    setNotes(notes);
    setFrameTheme({ base: "memo://files/" + folder.split("/").filter(Boolean).map((p) => encodeURIComponent(p) + "/").join("") });
    view.setState(makeState(text));
    this.setInfo({ title, created, modified });
    sendStats();
    if (focus == "title") { const t = $("title"); t.focus(); getSelection().selectAllChildren(t); }
    else if (focus == "text" && !text) view.focus(); // otherwise the cursor would show the first line's symbols
    else $("scroll").focus({ preventScroll: true }); // so that the keys that scroll do
    panel.draw();
    outline.set(outlineOn);
  },
  setInfo({ title, created, modified }) {
    if (title != null && document.activeElement != $("title")) $("title").textContent = title;
    if (created != null) $("created").textContent = created;
    if (modified != null) $("modified").textContent = modified;
  },
  setPath({ path, folder }) {
    context.path = path; context.folder = folder;
    view.dispatch({ effects: redraw.of(null) });
  },
  setNotes(notes) { if (setNotes(notes)) { view.dispatch({ effects: redraw.of(null) }); panel.soon(); outline.changed(); } },
  /** Whether the panel beside the note shows ("definitions" or ""), how wide it is, and how it sorts this note's terms ("name" or "note") and all notes' ("name" or "folder"). */
  setPanel(look) { panel.set(look); },
  /** Whether the sidebar shows this note's outline, which the page then sends it. */
  setOutline(on) { outlineOn = on; outline.set(on); },
  /** The headings that are in PDFs: {heading, nth, documents: [{path, name, page, pages, y}]}. */
  setLinked(list) { card.close(); setLinked(view, list); },
  /** The page that is open in the PDF viewer, {path, name, page, pages, y}, or null. */
  setViewed(place) { setViewed(view, place); },
  /** Goes to the heading that a pencil in the PDF viewer stands for. */
  goToLinked(heading, nth) { const at = placeOf(view.state.doc, heading, nth); if (at != null) showLine(view, at); },
  /** Opens the find bar, to look for these words if there are any. */
  find(words) { card.close(); commitCell(); return openFind(view, words); },
  /** What the find bar looks for is in the PDF beside the note {count} times, and `at` is the one gone to; null without a PDF. */
  found(state) { foundInPDF(state); },
  findAgain() { findAgain(); },
  /** Goes to the heading that is number `i` in the outline. */
  goToHeading(i) { return outline.go(i); },
  /** The tags in use in all notes, to suggest. */
  setTags(tags) { context.tags = tags; },
  /** What is defined in all notes: {path, line, source, created}. This note's own are read as they are typed. */
  setDefinitions(list) { context.definitions = readDefinitions(list); view.dispatch({ effects: redraw.of(null) }); panel.soon(); },
  /** The headings and labels of another note, which askHeadings asked for. */
  headings(path, found) { asked.get(path)?.(found); asked.delete(path); },
  setText(text) { replaceText(text); },
  /** Goes back to an earlier version: an edit like any other, which one undo takes back. */
  restore(text) { replaceText(text, [isolateHistory.of("full")]); },
  /** A version of the note as static HTML, with what differs from `other` marked if that is given: {html, changes}. */
  versionHTML(text, other) { return compareNotes(text, other, context, figure); },
  /** The app filed the picture of a graph or diagram whose text has this fingerprint. */
  pictureSaved(hash, name) { pictureSaved(hash, name); },
  /** Answers to saving an image from a website, {url, address, source, problem}, and to refreshing one, {src, url, address}: whether the note now uses the new file. */
  imageSaved(answer) { commitCell(); return imageSaved(view, answer); },
  imageRefreshed(answer) { if (answer.address) commitCell(); return imageRefreshed(view, answer); },
  /** A file in imgs was replaced by a newer one. */
  imageChanged(name) { imageChanged(name); },
  setSettings({ dark, style, guides, tabSize: size, codeLanguage: language, missingLanguages, highlight, dates, lineNumbers, wrapCode, definitions, closePairs, checkSpelling, autoMath: math, replacements, pictures: drawPictures }) {
    const root = document.documentElement;
    root.dataset.theme = dark ? "dark" : "light";
    for (const [name, value] of Object.entries(style)) root.style.setProperty("--" + name, value);
    root.classList.toggle("no-guides", !guides);
    root.classList.toggle("no-dates", !dates);
    root.classList.toggle("code-scrolls", !wrapCode);
    setFrameTheme({ dark });
    document.dispatchEvent(new Event("memo-theme"));
    pairing = closePairs;
    setGraphTyping({ closePairs });
    findingMath = math;
    setReplacements(replacements);
    setPicturesOn(drawPictures);
    codeLanguage = language;
    highlightColor = highlight;
    // How wide lines of code are has to be found out again when their font changes.
    const look = [lineNumbers, wrapCode, style.code, style["font-size"], style.width].join();
    if (look != codeLook.key) {
      Object.assign(codeLook, { numbers: lineNumbers, wraps: wrapCode, key: look });
      view.dispatch({ effects: redraw.of(null) });
    }
    if (missingLanguages.join() != codeLook.missing.join()) {
      codeLook.missing = missingLanguages;
      view.dispatch({ effects: redraw.of(null) });
    }
    if (definitions != defining.on) {
      defining.on = definitions;
      card.close();
      view.dispatch({ effects: redraw.of(null) });
      panel.draw();
    }
    if (checkSpelling != spelling) {
      spelling = checkSpelling;
      view.dispatch({ effects: spellcheck.reconfigure(spellAttributes()) });
      if (!spelling) clearSpellingMarks();
    }
    if (size != tab) {
      tab = size;
      view.dispatch({ effects: tabSize.reconfigure([indentUnit.of(" ".repeat(tab)), EditorState.tabSize.of(tab)]) });
    }
    view.requestMeasure();
  },
  command(name) {
    card.close();
    const block = document.activeElement?.closest?.(".memo-embed")?.memoBlock, writing = document.activeElement?.tagName == "TEXTAREA";
    if (block && !writing) {
      const answer = block.command?.(name);
      if (answer == "note") return COMMANDS[name](view); // undo takes back the last change to the note, made here or not
      if (answer) return true;
    }
    if (typingElsewhere()) {
      if (name == "undo" || name == "redo") { document.execCommand(name); return true; }
      if (name == "selectAll") { const el = document.activeElement; if (el.select) el.select(); else getSelection().selectAllChildren(el); return true; }
      if (["bold", "italic", "underline", "strike", "code", "definition"].includes(name) || name.startsWith("highlight")) return false;
    }
    commitCell();
    return COMMANDS[name]?.(view) ?? false;
  },
  kernel(events) {
    for (const event of events) { const cell = cells.get(event.cell); if (cell) applyEvent(cell, event); }
    view.dispatch({ effects: redraw.of(null) });
  },
  /** Inserts an image (or link) the app just filed; x and y are where it was dropped. */
  insert(text, x, y) {
    if (x != null) {
      const pos = view.posAtCoords({ x, y }, false);
      command.insertBlock(view, text, text.length, pos);
    } else {
      view.dispatch(view.state.replaceSelection(text), { scrollIntoView: true, userEvent: "input.paste" });
      view.focus();
    }
  },
  /** Returns the note's text for saving. `finish` also ends the editing of a table cell, as when quitting. */
  flush(finish) {
    if (finish) commitCell();
    clearTimeout(changeTimer);
    dirty = false;
    return view.state.doc.toString();
  },
  /** Goes to a place in the note: the first time some words appear, a heading, or a line's number. false if it isn't there. */
  show({ words, heading, line }) {
    if (heading != null) return showHeading(view, heading);
    if (line != null) { showLine(view, view.state.doc.line(Math.max(1, Math.min(line, view.state.doc.lines))).from, "center"); return true; }
    const at = words ? view.state.doc.toString().toLowerCase().indexOf(words.toLowerCase()) : -1;
    if (at < 0) return false;
    view.dispatch({ selection: EditorSelection.single(at, at + words.length), effects: EditorView.scrollIntoView(at, { y: "center" }) });
    view.focus();
    return true;
  },
  /** The note as static HTML, with its results, for the PDF. */
  exportHTML() {
    commitCell();
    ensureSyntaxTree(view.state, view.state.doc.length, 5000);
    const outputs = new Map();
    for (const place of view.state.field(cellPlaces)) { const cell = cells.get(place.id); if (cell) outputs.set(place.pos, outputHTML(cell)); }
    return renderNote(view.state.doc.toString(), { ...context, codeNumbers: codeLook.numbers }, outputs, figure);
  },
  // For the app's tests.
  test: { get view() { return view; }, cells, run, runAll, blocksIn, cellPlaces, folds, definitions: () => termsOf(view.state.doc).definitions },
};

setupPage();
setDrawers({ graph: graphPicture, diagram: diagramPicture });
/** Opens where something is defined, and a link in a meaning, which counts from the note the meaning is in. */
const go = (d) => { if (d.path == context.path) showLine(view, view.state.doc.line(Math.min(d.line, view.state.doc.lines)).from, "center"); else send("open", { kind: "note", target: d.path, line: d.line }); };
const follow = (text, folder) => { const link = resolveLink(text, folder, context.index); if (link) send("open", link); };
/** The equation with this label, in the form of a definition, for its card. */
function equationCard(label) {
  const row = ownEquations(view.state.doc).labels.get(labelKey(label));
  return row ? [{ names: [`Equation ${row.number}`], body: `$$${row.eq.shown}$$`, path: context.path, line: row.eq.line }] : [];
}
let outlineOn = false;
const outline = makeOutline({ view: () => view, scroller: $("scroll") });
const panel = makePanel({ root: $("panel"), view: () => view, figure, go, follow, define: () => { definition(view); view.focus(); } });
view = new EditorView({ state: makeState(""), parent: $("editor") });
const card = makeCard({ area: $("editor"), figure, pages: fillPages, find: (id) => (id[0] == "=" ? equationCard(id.slice(1)) : termsOf(view.state.doc).get(id)), go, follow });
// Equations change size once their fonts arrive: measure again, so clicks keep landing on the line under the pointer.
document.fonts?.addEventListener?.("loadingdone", () => view.requestMeasure());
window.addEventListener("error", (e) => send("problem", { text: `${e.message} (${e.filename}:${e.lineno})` }));
send("ready");
