// Turns a note into static HTML: whole notes for PDF export, and single pieces (table cells) for the editor.
import { classHighlighter, highlightCode } from "@lezer/highlight";
import { parser, parseLine, parseTable, readFence, dedent, codeLanguage, known, PICTURE } from "./syntax.js";
import { resolveLink, splitLabel, headingsOf, headingKey } from "./links.js";
import { renderMath } from "./math.js";
import { escapeHTML } from "./text.js";
import { definitionAt } from "./terms.js";
import { readHighlight, highlightClass } from "./highlight.js";
import { lazyEquations } from "./equations.js";
import { isWeb, sourceIn, versionOf, boxHTML, captionHTML } from "./webimages.js";

const TAGS = {
  Emphasis: ["em", ""], StrongEmphasis: ["strong", ""], Underline: ["span", "md-underline"],
  Strikethrough: ["s", ""], InlineCode: ["code", "md-code"],
};
const HIDDEN = new Set(["EmphasisMark", "UnderlineMark", "HighlightMark", "StrikethroughMark", "CodeMark", "LinkMark", "NoteLinkMark", "HeaderMark", "QuoteMark", "ListMark", "MathMark", "CodeInfo", "LinkTitle"]);

/** Splits "caption|300" (a width set by dragging an image's corner) into its parts. */
export function imageParts(alt) {
  const m = /^(.*?)\|(\d{2,4})(?:x\d+)?$/.exec(alt); // Obsidian may write a height too
  return m ? { alt: m[1], width: Number(m[2]) } : { alt, width: null };
}

/**
 * Images are written as imgs/name.png, from the top of Memos. The app serves them at memo://files/. It also gets the link as
 * it is written and the folder of its note, because other apps write images in other ways: see FileIndex in Links.swift.
 * One on a website has none, so that nothing can load it: see webimages.js.
 */
export function imageURL(src, folder = null) {
  if (isWeb(src)) return "";
  if (/^data:/i.test(src)) return src;
  let path = src.replace(/^<|>$/g, "");
  try { path = decodeURI(path); } catch { /* keep as typed */ }
  return "memo://files/" + path.replace(/^\/+/, "").split("/").map(encodeURIComponent).join("/") + (folder == null ? "" : `?link=${encodeURIComponent(path)}&from=${encodeURIComponent(folder)}${versionOf(path) ? "&version=" + versionOf(path) : ""}`);
}

export function readImage(node, slice) {
  const source = slice(node.from, node.to);
  const url = node.getChild("URL");
  // Between two brackets the name is as it is, with nothing written as %20, and what follows the | is a caption, a width or both.
  if (source.startsWith("![[") && url) {
    const { alt, width } = imageParts("|" + source.slice(url.to - node.from, -2).trim().replace(/^\|/, ""));
    const src = slice(url.from, url.to);
    return { alt: alt.replace(/^\|/, ""), width, src: isWeb(src) ? src : src.replace(/%/g, "%25"), title: "", source: null };
  }
  const mark = node.getChild("LinkTitle"), title = mark ? slice(mark.from + 1, mark.to - 1) : "", src = url ? slice(url.from, url.to).replace(/^<|>$/g, "") : "";
  return { ...imageParts(/^!\[([^\]]*)\]/.exec(source)?.[1] || ""), src, title, source: isWeb(src) ? null : sourceIn(title) };
}

/** Where the # before a link's heading is in its text, or -1. */
export const headingMark = (text, link) => (link.heading && text.trimEnd().endsWith("#" + link.heading) ? text.trimEnd().length - link.heading.length - 1 : -1);
/** What stands in for that #: "Cells#Membrane" shows as "Cells › Membrane", and "#Membrane" as "Membrane". */
export const headingSign = (link) => (link.kind == "heading" ? "" : " › ");
function linkLabel(text, link) {
  if (link.kind == "equation") return link.row.number;
  const at = headingMark(text, link);
  return at < 0 ? text : text.slice(0, at) + headingSign(link) + text.slice(at + 1);
}

/** The keys of a note's headings, worked out when a link first asks for them. */
export function headingKeys(text) {
  let keys = null;
  return () => (keys ||= new Set(headingsOf(text()).map((h) => headingKey(h.text))));
}

/** Renders the inline content of [from, to), clipped to it, from a parsed tree. */
function inline(tree, slice, from, to, context) {
  const render = (node, start, end) => {
    let out = "", pos = start;
    for (let child = node.firstChild; child; child = child.nextSibling) {
      if (child.to <= start || child.from >= end) continue;
      const a = Math.max(child.from, start), b = Math.min(child.to, end);
      if (a > pos) out += words(slice(pos, a));
      out += one(child, a, b);
      pos = b;
    }
    return out + (pos < end ? words(slice(pos, end)) : "");
  };
  // In the editor, terms are marked, except in links and code (see TableWidget).
  let quiet = 0;
  const words = (text) => (context.mark && !quiet ? context.mark(text) : escapeHTML(text));
  const quietly = (run) => { quiet++; try { return run(); } finally { quiet--; } };
  const resolve = (text) => resolveLink(text, context.folder, context.index, context.headings, context.equations);
  const anchor = (link, text, body) => (link.kind == "web" ? `<a class="md-link" href="${escapeHTML(link.target)}">${body}</a>` : `<span class="md-link" data-link="${escapeHTML(text)}"${link.kind == "equation" ? ` data-equation="${escapeHTML(link.row.labels[0])}"` : ""}>${body}</span>`);
  const one = (node, a, b) => {
    const name = node.name;
    if (HIDDEN.has(name)) return "";
    if (TAGS[name]) {
      const [tag, cls] = TAGS[name];
      return `<${tag}${cls ? ` class="${cls}"` : ""}>${name == "InlineCode" ? quietly(() => render(node, a, b)) : render(node, a, b)}</${tag}>`;
    }
    if (name == "Highlight") {
      const [first, last] = node.getChildren("HighlightMark"), { color, length, hides } = readHighlight(slice(first.to, last.from));
      return `<mark class="${highlightClass(color)}">${render(node, hides ? Math.max(a, first.to + length) : a, b)}</mark>`;
    }
    if (name == "InlineMath") return (context.math || renderMath)(slice(node.from, node.to).replace(/^\$+|\$+$/g, ""), slice(node.from, node.from + 2) == "$$");
    if (name == "Escape") return escapeHTML(slice(node.from + 1, node.to));
    if (name == "Image") {
      const image = readImage(node, slice);
      if (!image.src) return escapeHTML(slice(a, b));
      if (isWeb(image.src)) return boxHTML(image.src, context.live);
      const shown = `<img class="md-image" src="${escapeHTML(imageURL(image.src, context.folder))}" alt="${escapeHTML(image.alt)}"${image.width ? ` style="width:${image.width}px"` : ""}>`;
      return image.source && context.live ? `<span class="md-image-wrap">${captionHTML(image.src, image.source)}${shown}</span>` : shown;
    }
    if (name == "NoteLink") {
      const text = slice(node.from, node.to).replace(/^\[+|\]+$/g, "");
      const label = slice(node.from, node.from + 2) == "[[" && splitLabel(text, context.folder, context.index), labelled = label && resolve(label.target);
      if (labelled) return anchor(labelled, label.target, escapeHTML(text.slice(label.from)));
      const link = resolve(text);
      if (link) return anchor(link, text, escapeHTML(linkLabel(text, link)));
      return "[" + render(node, a, b) + "]";
    }
    if (name == "Link") {
      const url = node.getChild("URL");
      if (!url) return escapeHTML(slice(a, b));
      const marks = node.getChildren("LinkMark");
      const body = quietly(() => render(node, marks[0].to, marks[1].from));
      const address = slice(url.from, url.to), link = resolve(address);
      return link ? anchor(link, address, body) : body;
    }
    if (name == "URL" || name == "Autolink") {
      const text = slice(node.from, node.to).replace(/^<|>$/g, "");
      const link = resolve(text.includes("@") && !/^\w+:/.test(text) ? "mailto:" + text : text);
      return link ? anchor(link, text, escapeHTML(text)) : escapeHTML(text);
    }
    if (name == "Tag") return `<span class="md-tag">${escapeHTML(slice(a, b))}</span>`;
    return render(node, a, b);
  };
  return render(tree.topNode, from, to);
}

export function renderInline(text, context) {
  // A leading zero-width mark keeps "- x" or "# x" inside a table cell from becoming a list or heading.
  const source = "\u200b" + text.replace(/\\\|/g, "|");
  return inline(parser.parse(source), (a, b) => source.slice(a, b), 1, source.length, context);
}

function renderTable(source, context) {
  const { rows, align, columns } = parseTable(source);
  const cell = (tag, c, i) => `<${tag}${align[i] ? ` style="text-align:${align[i]}"` : ""}>${c ? renderInline(c.text, context) : ""}</${tag}>`;
  const row = (tag, cells) => "<tr>" + Array.from({ length: columns }, (_, i) => cell(tag, cells[i], i)).join("") + "</tr>";
  return `<table class="md-table"><thead>${row("th", rows[0])}</thead><tbody>${rows.slice(1).map((r) => row("td", r)).join("")}</tbody></table>`;
}

function renderCode(code, info) {
  const language = codeLanguage(info);
  if (!language) return escapeHTML(code);
  let out = "";
  highlightCode(code, language.parser.parse(code), classHighlighter,
    (text, cls) => { out += cls ? `<span class="${cls}">${escapeHTML(text)}</span>` : escapeHTML(text); },
    () => { out += "\n"; });
  return out;
}

/** Code with each line's number, for the PDF. No tag goes on from one line to the next. */
function numbered(html) {
  const lines = html.split("\n");
  return `<span style="--digits:${String(lines.length).length}">${lines.map((line, i) => `<span class="code-line" data-line="${i + 1}">${line || "&#8203;"}</span>`).join("")}</span>`;
}

/**
 * A note's lines and blocks in order, as {kind, source, html}. A line's html is open + body + close, so that its words
 * can be compared with another version's. `outputs` and `figures` are as for renderNote. `context.partial` is for a part
 * of a note, which can't tell what number an equation has.
 */
export function renderPieces(text, context, outputs = new Map(), figures = () => null) {
  const equations = lazyEquations(() => text);
  context = { ...context, headings: headingKeys(() => text), equations };
  const tree = parser.parse(text);
  const slice = (a, b) => text.slice(a, b);
  const blocks = [];
  tree.iterate({
    enter(ref) {
      if (["FencedCode", "BlockMath", "Table", "HorizontalRule"].includes(ref.name)) { blocks.push(ref.node); return false; }
    },
  });
  const pieces = [];
  let pos = 0, b = 0;
  while (pos <= text.length) {
    let end = text.indexOf("\n", pos);
    if (end < 0) end = text.length;
    while (b < blocks.length && blocks[b].to < pos) b++;
    const block = blocks[b];
    if (block && block.from <= end && block.from >= pos) {
      const source = slice(block.from, block.to), piece = { kind: block.name, source, html: "" };
      if (block.name == "HorizontalRule") piece.html = "<hr>";
      else if (block.name == "Table") piece.html = renderTable(source, context);
      else if (block.name == "BlockMath") piece.html = `<div class="md-math-block">${renderMath(equations().starts.get(block.from)?.[context.partial ? "plain" : "shown"] ?? source.replace(/^\$\$|\$\$\s*$/g, ""), true)}</div>`;
      else {
        const fence = readFence(block, slice), code = dedent(fence.code, block.from - pos), figure = figures(fence, code);
        const label = known(fence.info)?.label || fence.info;
        if (figure) { piece.kind = "Figure"; piece.html = figure; }
        else {
          piece.open = `<div class="md-fence">${label ? `<div class="md-fence-label">${escapeHTML(label)}</div>` : ""}<pre>`;
          piece.body = context.codeNumbers ? numbered(renderCode(code, fence.info)) : renderCode(code, fence.info);
          piece.close = "</pre></div>";
          piece.html = piece.open + piece.body + piece.close;
        }
        piece.html += outputs.get(block.from) || "";
      }
      pieces.push(piece);
      end = text.indexOf("\n", Math.max(block.to, pos));
      if (end < 0) end = text.length;
      pos = end + 1;
      // The picture of a graph or diagram, for other apps: the figure above already shows it.
      if (piece.kind == "Figure" && pos <= text.length) {
        let after = text.indexOf("\n", pos);
        if (after < 0) after = text.length;
        if (PICTURE.test(text.slice(pos, after))) pos = after + 1;
      }
      continue;
    }
    const line = text.slice(pos, end), info = parseLine(line);
    const head = definitionAt(line), start = pos + info.markTo;
    const body = head ? `<span class="md-defined">${inline(tree, slice, start, pos + head.to, context)}</span>: ${inline(tree, slice, pos + head.body, end, context)}`
      : inline(tree, slice, start, end, context) || "&#8203;";
    const pad = `style="--level:${info.level}"`;
    const item = (cls, marker) => [`<div class="md-line md-item${cls}" ${pad}><span class="md-marker">${marker}</span><span>`, "</span></div>"];
    const [open, close] = info.kind == "heading" ? [`<div class="md-line md-h${info.depth}">`, "</div>"]
      : info.kind == "quote" ? ['<div class="md-line md-quote">', "</div>"]
      : info.kind == "check" ? item(info.checked ? " md-done" : "", `<span class="md-box${info.checked ? " on" : ""}"></span>`)
      : info.kind == "bullet" ? item("", '<span class="md-bullet">•</span>')
      : info.kind == "number" ? item("", escapeHTML(line.slice(info.markFrom, info.markTo).trim()))
      : [`<div class="md-line" ${pad}>`, "</div>"];
    pieces.push({ kind: "Line", source: line, open, body, close, html: open + body + close });
    pos = end + 1;
  }
  return pieces;
}

/** Renders a whole note. `outputs` maps a code block's start offset to the HTML of its output; `figures(fence, code)` gives the picture for a graph or diagram. */
export const renderNote = (...note) => renderPieces(...note).map((piece) => piece.html).join("");
