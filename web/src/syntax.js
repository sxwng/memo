// Memo's Markdown dialect: the @lezer/markdown parser plus underline, highlight, math, [bracket links] and #tags.
// Both the live editor (editor.js) and the PDF renderer (render.js) use what is defined here.
import { markdown } from "@codemirror/lang-markdown";
import { StreamLanguage } from "@codemirror/language";
import { Table, Strikethrough, Autolink } from "@lezer/markdown";
import { pythonLanguage } from "@codemirror/lang-python";
import { javaLanguage } from "@codemirror/lang-java";
import { cppLanguage } from "@codemirror/lang-cpp";
import { javascriptLanguage, typescriptLanguage } from "@codemirror/lang-javascript";
import { htmlLanguage } from "@codemirror/lang-html";
import { cssLanguage } from "@codemirror/lang-css";
import { r as rMode } from "@codemirror/legacy-modes/mode/r";
import { shell as shellMode } from "@codemirror/legacy-modes/mode/shell";
import { sqlite as sqlMode } from "@codemirror/legacy-modes/mode/sql";
import { swift as swiftMode } from "@codemirror/legacy-modes/mode/swift";
import { ruby as rubyMode } from "@codemirror/legacy-modes/mode/ruby";
import { julia as juliaMode } from "@codemirror/legacy-modes/mode/julia";
import { oCaml as ocamlMode } from "@codemirror/legacy-modes/mode/mllike";
import { COLORED, TYPES, coloring } from "./colors.js";
import { withoutDots } from "./highlight.js";

const rLanguage = StreamLanguage.define(rMode);
const shellLanguage = StreamLanguage.define(shellMode);
const sqlLanguage = StreamLanguage.define(sqlMode);
const swiftLanguage = StreamLanguage.define(swiftMode);
const rubyLanguage = StreamLanguage.define(rubyMode);
const juliaLanguage = StreamLanguage.define(juliaMode);
const ocamlLanguage = StreamLanguage.define(coloring(ocamlMode, TYPES, "typeName"));

/** The languages Memo can run. `id` is what the app's kernels are called. */
export const RUNNABLE = [
  { id: "python", label: "Python", names: ["python", "py", "python3"], language: pythonLanguage },
  { id: "java", label: "Java", names: ["java"], language: javaLanguage },
  { id: "c", label: "C", names: ["c"], language: cppLanguage },
  { id: "cpp", label: "C++", names: ["cpp", "c++", "cc", "cxx"], language: cppLanguage },
  { id: "javascript", label: "JavaScript", names: ["javascript", "js", "node", "mjs"], language: javascriptLanguage },
  { id: "typescript", label: "TypeScript", names: ["typescript", "ts", "mts"], language: typescriptLanguage },
  { id: "html", label: "HTML", names: ["html"], language: htmlLanguage },
  { id: "css", label: "CSS", names: ["css"], language: cssLanguage },
  { id: "r", label: "R", names: ["r"], language: rLanguage },
  { id: "sql", label: "SQL", names: ["sql", "sqlite"], language: sqlLanguage },
  { id: "swift", label: "Swift", names: ["swift"], language: swiftLanguage },
  { id: "ruby", label: "Ruby", names: ["ruby", "rb"], language: rubyLanguage },
  { id: "julia", label: "Julia", names: ["julia", "jl"], language: juliaLanguage },
  { id: "ocaml", label: "OCaml", names: ["ocaml", "ml", "mli"], language: ocamlLanguage },
  { id: "terminal", label: "Terminal", names: ["terminal"], language: shellLanguage },
];
/** Blocks that show as something to work with instead of text. They are always live, so they have no Run. */
export const EMBEDDED = [{ id: "graph", label: "Graph", names: ["graph"] }, { id: "diagram", label: "Diagram", names: ["diagram"] }];

/** The menu of a block's language: what works on this Mac, then what is only colored, then the languages in `missing`, which can be written but not run. */
export function languageMenu(missing) {
  const all = [...RUNNABLE, ...EMBEDDED], gone = (l) => missing.includes(l.id);
  return { ready: all.filter((l) => !gone(l)), colored: COLORED.filter((l) => l.listed), missing: all.filter(gone) };
}

const infoName = (info) => (info || "").trim().split(/[\s{,]/)[0].toLowerCase();

export function runnable(info) {
  const name = infoName(info);
  return RUNNABLE.find((l) => l.names.includes(name)) || null;
}

export function embedded(info) {
  const name = infoName(info);
  return EMBEDDED.find((l) => l.names.includes(name)) || null;
}

/** The language of a code block, whether Memo can run it or only color it. */
export function known(info) {
  const name = infoName(info);
  return runnable(name) || COLORED.find((l) => l.names.includes(name)) || null;
}

export const codeLanguage = (info) => known(info)?.language || null;

const isSpace = (s) => /^\s?$/.test(s);
const isWord = (s) => /[\p{L}\p{N}]/u.test(s);

// __underline__ (plain Markdown would make this bold).
const UnderlineDelim = { resolve: "Underline", mark: "UnderlineMark" };
const Underline = {
  defineNodes: [{ name: "Underline" }, { name: "UnderlineMark" }],
  parseInline: [{
    name: "Underline",
    before: "Emphasis",
    parse(cx, next, pos) {
      if (next != 95 || cx.char(pos + 1) != 95) return -1;
      const before = cx.slice(pos - 1, pos), after = cx.slice(pos + 2, pos + 3);
      const open = !isSpace(after) && !isWord(before), close = !isSpace(before) && !isWord(after);
      return cx.addDelimiter(UnderlineDelim, pos, pos + 2, open, close);
    },
  }],
};

// ==highlight==
const HighlightDelim = { resolve: "Highlight", mark: "HighlightMark" };
const Highlight = {
  defineNodes: [{ name: "Highlight" }, { name: "HighlightMark" }],
  parseInline: [{
    name: "Highlight",
    after: "Emphasis",
    parse(cx, next, pos) {
      if (next != 61 || cx.char(pos + 1) != 61 || cx.char(pos + 2) == 61 || cx.slice(pos - 1, pos) == "=") return -1;
      const before = cx.slice(pos - 1, pos), after = cx.slice(pos + 2, pos + 3);
      return cx.addDelimiter(HighlightDelim, pos, pos + 2, !isSpace(after), !isSpace(before));
    },
  }],
};

// $inline$ and $$display$$ math. Prices such as "$5 and $10" stay text: the closing $ may not follow
// a space or come right before a digit.
const opensMath = (text) => /^\$\$/.test(text);
const MathSyntax = {
  defineNodes: [{ name: "InlineMath" }, { name: "BlockMath", block: true }, { name: "MathMark" }],
  parseInline: [{
    name: "InlineMath",
    before: "Escape",
    parse(cx, next, pos) {
      if (next != 36) return -1;
      const width = cx.char(pos + 1) == 36 ? 2 : 1;
      const start = pos + width;
      if (width == 1 && isSpace(cx.slice(start, start + 1))) return -1;
      for (let i = start; i < cx.end; i++) {
        const ch = cx.char(i);
        if (ch == 92) { i++; continue; }
        if (ch == 10 && width == 1) return -1;
        if (ch != 36) continue;
        if (width == 2) {
          if (cx.char(i + 1) != 36) continue;
        } else if (/\s/.test(cx.slice(i - 1, i)) || /\d/.test(cx.slice(i + 1, i + 2))) return -1;
        if (i == start) return -1;
        return cx.addElement(cx.elt("InlineMath", pos, i + width, [
          cx.elt("MathMark", pos, start), cx.elt("MathMark", i, i + width),
        ]));
      }
      return -1;
    },
  }],
  parseBlock: [{
    name: "BlockMath",
    before: "FencedCode",
    parse(cx, line) {
      const first = line.text.slice(line.pos);
      if (!opensMath(first)) return false;
      const from = cx.lineStart + line.pos;
      const closedAt = (to) => {
        cx.addElement(cx.elt("BlockMath", from, to, [cx.elt("MathMark", from, from + 2), cx.elt("MathMark", to - 2, to)]));
        cx.nextLine();
        return true;
      };
      if (/^\$\$.+?\$\$\s*$/.test(first)) return closedAt(from + first.trimEnd().length);
      if (first.slice(2).includes("$$")) return false;
      // Only a block once it is closed, so typing $$ never swallows the rest of the note.
      const rest = cx.input.read(cx.lineStart + line.text.length, Math.min(cx.input.length, cx.lineStart + 20000));
      if (!/\$\$[ \t]*(\n|$)/.test(rest)) return false;
      while (cx.nextLine()) {
        const end = line.text.trimEnd();
        if (end.endsWith("$$")) return closedAt(cx.lineStart + end.length);
      }
      cx.addElement(cx.elt("BlockMath", from, cx.prevLineEnd(), [cx.elt("MathMark", from, from + 2)]));
      return true;
    },
    endLeaf: (_cx, line) => opensMath(line.text.slice(line.pos)),
  }],
};

// [note path or web address] and [[note]]. [text](address) is left to the standard link parser.
const NoteLink = {
  defineNodes: [{ name: "NoteLink" }, { name: "NoteLinkMark" }],
  parseInline: [{
    name: "NoteLink",
    before: "Link",
    parse(cx, next, pos) {
      if (next != 91 || cx.slice(pos - 1, pos) == "!") return -1;
      const width = cx.char(pos + 1) == 91 ? 2 : 1;
      const start = pos + width;
      for (let i = start; i < cx.end; i++) {
        const ch = cx.char(i);
        if (ch == 10 || ch == 91) return -1;
        if (ch != 93) continue;
        if (width == 2 && cx.char(i + 1) != 93) return -1;
        const inner = cx.slice(start, i);
        if (!inner.trim() || (width == 1 && (/^([xX-]|\d+)$/.test(inner) || cx.char(i + 1) == 40))) return -1;
        return cx.addElement(cx.elt("NoteLink", pos, i + width, [
          cx.elt("NoteLinkMark", pos, start),
          ...cx.parser.parseInline(inner, start),
          cx.elt("NoteLinkMark", i, i + width),
        ]));
      }
      return -1;
    },
  }],
};

/** ![[photo.png]] or ![[photo.png|300]], as Obsidian writes images. Other things it shows this way stay text. */
const IMAGE_EMBED = /^!\[\[([^[\]|\n]+\.(?:png|jpe?g|gif|webp|hei[cf]|tiff?|bmp|svg|avif))[ \t]*(\|[^[\]\n]*)?\]\]/i;
const ImageEmbed = {
  parseInline: [{
    name: "ImageEmbed",
    before: "Image",
    parse(cx, next, pos) {
      if (next != 33 || cx.char(pos + 1) != 91 || cx.char(pos + 2) != 91) return -1;
      const m = IMAGE_EMBED.exec(cx.slice(pos, Math.min(cx.end, pos + 1000)));
      if (!m) return -1;
      const start = pos + 3, end = pos + m[0].length;
      return cx.addElement(cx.elt("Image", pos, end, [cx.elt("LinkMark", pos, start), cx.elt("URL", start, start + m[1].length), cx.elt("LinkMark", end - 2, end)]));
    },
  }],
};

/** What a tag may be: words of letters, digits, - and _, with / between levels, as in #math/calculus. TAG_BEFORE is what
 * may come right before the #. Mirrored by NoteScan in NoteLinks.swift. */
const WORD = "[\\p{L}\\p{N}\\p{M}_](?:[\\p{L}\\p{N}\\p{M}_-]*[\\p{L}\\p{N}\\p{M}_])?";
const TAG = new RegExp(`^${WORD}(?:/${WORD})*`, "u");
const TAG_BEFORE = /^[\s\u200b([{"'“‘«*_=~>|,;—–\uDD34\uDD35\uDFE0-\uDFE3]?$/u; // the last six end a highlight's dot
/** The tag that starts with the # at the start of `text`, without the #, or null. #1 is a number, not a tag. */
export function readTag(text, before = "") {
  if (text[0] != "#" || !TAG_BEFORE.test(before)) return null;
  const tag = TAG.exec(text.slice(1))?.[0];
  return tag && /\p{L}/u.test(tag) ? tag : null;
}
const Tag = {
  defineNodes: [{ name: "Tag" }],
  parseInline: [{
    name: "Tag",
    parse(cx, next, pos) {
      const tag = next == 35 && readTag(cx.slice(pos, Math.min(cx.end, pos + 200)), cx.slice(pos - 1, pos));
      return tag ? cx.addElement(cx.elt("Tag", pos, pos + 1 + tag.length)) : -1;
    },
  }],
};

export const memoMarkdown = markdown({
  addKeymap: false,
  completeHTMLTags: false,
  pasteURLAsLink: false,
  codeLanguages: codeLanguage,
  extensions: [
    Table, Strikethrough, Autolink, Underline, Highlight, MathSyntax, NoteLink, ImageEmbed, Tag,
    { remove: ["IndentedCode", "SetextHeading", "LinkReference", "HTMLBlock", "HTMLTag"] },
  ],
});
export const parser = memoMarkdown.language.parser;

/** Columns of one indentation level in text (not code). A tab counts as one level. */
export const INDENT = 4;

/**
 * Reads a line's structure: indentation, heading, quote, and list marker. Markers are read per line,
 * not from the Markdown tree, because (1), [1] and [-] aren't lists in standard Markdown.
 */
export function parseLine(text) {
  const heading = /^(#{1,6})[ \t]+/.exec(text);
  if (heading) return { kind: "heading", depth: heading[1].length, indent: 0, level: 0, markFrom: 0, markTo: heading[0].length };
  const quote = /^((?:>[ \t]?)+)/.exec(text);
  if (quote) return { kind: "quote", depth: quote[1].replace(/[^>]/g, "").length, indent: 0, level: 0, markFrom: 0, markTo: quote[0].length };
  const indent = /^[ \t]*/.exec(text)[0].length;
  let columns = 0;
  for (const c of text.slice(0, indent)) columns += c == "\t" ? INDENT : 1;
  const line = { kind: null, indent, level: Math.floor(columns / INDENT), columns, markFrom: indent, markTo: indent };
  const rest = text.slice(indent);
  let m;
  if ((m = /^((?:[-*+][ \t]+)?)\[([ xX-])\](?:[ \t]+|$)/.exec(rest)) && (m[1] || m[2] != " ")) {
    const box = indent + m[1].length;
    return { ...line, kind: "check", markTo: indent + m[0].length, box, checked: /x/i.test(m[2]), state: m[2], bullet: m[1] };
  }
  if ((m = /^[-*+][ \t]+/.exec(rest)) && !/^([-*_])[ \t]*(?:\1[ \t]*){2,}$/.test(rest)) {
    return { ...line, kind: "bullet", markTo: indent + m[0].length };
  }
  if ((m = /^(?:(\d{1,9})([.)])|\((\d{1,9})\)|\[(\d{1,9})\])[ \t]+/.exec(rest))) {
    const number = Number(m[1] ?? m[3] ?? m[4]);
    const style = m[1] != null ? m[2] : m[3] != null ? "()" : "[]";
    return { ...line, kind: "number", markTo: indent + m[0].length, number, style };
  }
  return line;
}

export function numberMarker(number, style) {
  return style == "()" ? `(${number})` : style == "[]" ? `[${number}]` : `${number}${style}`;
}

/** Splits a table row into cells with their offsets in `text`. Escaped pipes (\|) don't split. */
export function splitRow(text) {
  const cells = [];
  let start = 0, i = 0;
  const push = (end) => {
    const raw = text.slice(start, end);
    const lead = raw.length - raw.trimStart().length;
    const from = raw.trim() ? start + lead : start + Math.min(1, raw.length);
    cells.push({ text: raw.trim(), from, to: from + raw.trim().length });
  };
  i = start = /^\s*\|?/.exec(text)[0].length;
  for (; i < text.length; i++) {
    if (text[i] == "\\") i++;
    else if (text[i] == "|") { push(i); start = i + 1; }
  }
  if (text.slice(start).trim()) push(text.length);
  return cells;
}

export function parseTable(source) {
  const lines = source.split("\n");
  let offset = 0;
  const rows = [];
  let align = [];
  lines.forEach((text, i) => {
    const cells = splitRow(text).map((c) => ({ ...c, from: c.from + offset, to: c.to + offset }));
    if (i == 1) align = cells.map((c) => (/^:-*:$/.test(c.text) ? "center" : /-:$/.test(c.text) ? "right" : /^:/.test(c.text) ? "left" : ""));
    else rows.push(cells);
    offset += text.length + 1;
  });
  return { rows, align, columns: rows[0]?.length || 0 };
}

export function formatTable(rows, align) {
  const row = (cells) => "| " + cells.join(" | ") + " |";
  const rule = align.map((a) => (a == "center" ? ":---:" : a == "right" ? "---:" : a == "left" ? ":---" : "---"));
  return [row(rows[0]), row(rule), ...rows.slice(1).map(row)].join("\n");
}

/** A fenced block's language line, code and position, read from its syntax node. `doc` is (from, to) => string. */
export function readFence(node, slice) {
  const info = node.getChild("CodeInfo");
  const marks = node.getChildren("CodeMark");
  const source = slice(node.from, node.to);
  const firstBreak = source.indexOf("\n");
  const closed = marks.length > 1;
  let code = firstBreak < 0 ? "" : source.slice(firstBreak + 1);
  if (closed) code = code.slice(0, Math.max(0, code.lastIndexOf("\n")));
  else if (firstBreak < 0) code = "";
  if (closed && code == source.slice(firstBreak + 1)) code = "";
  return { info: info ? slice(info.from, info.to) : "", code, closed, infoFrom: marks[0]?.to ?? node.from, infoTo: info ? info.to : marks[0]?.to ?? node.from };
}

/** Removes a fence's own indentation (a block inside a list) from its code. */
export function dedent(code, columns) {
  if (!columns) return code;
  return code.split("\n").map((l) => l.replace(new RegExp(`^[ \\t]{0,${columns}}`), "")).join("\n");
}

/** What the word and character counts count: the note's text without its Markdown symbols. */
function plainText(text) {
  return withoutDots(text)
    .replace(/^[ \t]*(```+|~~~+)[ \t]*(?:graph|diagram)\b.*\n(?:[\s\S]*?\n)??[ \t]*\1[ \t]*$/gim, "") // pictures, not writing
    .replace(/^[ \t]*(```|~~~).*$/gm, "")
    .replace(/^[ \t]*\|?[ \t]*:?-+:?[ \t]*(\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$/gm, "")
    .replace(/!\[[^\]\n]*\]\([^)\n]*\)/g, "")
    .replace(/!\[\[[^[\]\n]*\]\]/g, "")
    .replace(/\[\[[^[\]|\n]+\|([^[\]\n]+)\]\]/g, "$1")
    .replace(/\[([^\]\n]*)\]\([^)\n]*\)/g, "$1")
    .replace(/^[ \t]*(?:[-*+][ \t]+)?\[[ xX-]\][ \t]+/gm, "")
    .replace(/^[ \t]*(?:#{1,6}|[-*+]|(?:>[ \t]?)+)[ \t]+/gm, "")
    .replace(/\*\*|__|==|~~|\$\$|`/g, "")
    .replace(/\*(?!\s)([^*\n]*[^\s*])\*/g, "$1")
    .replace(/\$(?!\s)([^$\n]*[^\s$])\$(?!\d)/g, "$1");
}

export function counts(text) {
  const plain = plainText(text);
  const words = plain.match(/[\p{L}\p{N}]+(?:['’\-.,][\p{L}\p{N}]+)*/gu);
  return { words: words ? words.length : 0, characters: [...plain.replace(/\n/g, "")].length };
}

/** The line under a graph or diagram block that gives other apps its picture: its kind, and the file in imgs. */
export const PICTURE = /^[ \t]*!\[(Graph|Diagram)\]\(imgs\/([^()\s/]+_(?:graph|diagram)\d+\.png)\)[ \t]*$/;
