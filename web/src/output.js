// Code block results: what each run printed, drew or returned, and how that is shown under the block.
import { send } from "./bridge.js";

/** cell id → {id, lang, status, items, version, ...}. Positions live in the editor state, not here. */
export const cells = new Map();
let nextCell = 1;
export const newCellId = () => `c${nextCell++}`;

const MAX_TEXT = 200_000;

export function resetCell(id, lang, wantsInput) {
  const old = cells.get(id);
  const cell = { id, lang, status: "queued", items: [], version: (old?.version || 0) + 1, wantsInput, prompt: null, height: old?.height, seconds: null };
  cells.set(id, cell);
  return cell;
}

const stripANSI = (s) => s.replace(/\x1b\[[0-9;?]*[ -/]*[@-~]/g, "").replace(/\x1b\][^\x07]*\x07/g, "");

/** Applies \r the way a terminal does, so progress bars redraw their line instead of piling up. */
function carriage(text) {
  if (!text.includes("\r")) return text;
  return text.replace(/\r+\n/g, "\n").split("\n").map((line) => {
    const parts = line.split("\r");
    let shown = parts[0];
    for (const part of parts.slice(1)) if (part) shown = part + shown.slice(part.length);
    return shown;
  }).join("\n");
}

export function applyEvent(cell, event) {
  cell.version++;
  const last = cell.items[cell.items.length - 1];
  switch (event.type) {
    case "started":
      cell.status = "running";
      // Any command may ask something. The box for an answer waits a moment, so quick commands don't make it flash.
      if (cell.lang == "terminal") setTimeout(() => { if (cell.status == "running") { cell.wantsInput = true; cell.version++; document.getElementById("editor")?.dispatchEvent(new CustomEvent("memo-output")); } }, 900);
      break;
    case "stream": {
      const text = stripANSI(event.text);
      let item = last;
      if (!item || item.type != "text" || item.stream != event.stream) cell.items.push((item = { type: "text", stream: event.stream, text: "", rev: 0 }));
      item.text = carriage(item.text + text);
      if (item.text.length > MAX_TEXT) item.text = "… earlier output hidden …\n" + item.text.slice(-MAX_TEXT / 2);
      item.rev++;
      break;
    }
    case "result": cell.items.push({ type: "text", stream: "result", text: event.text, rev: 0 }); break;
    case "error": cell.items.push({ type: "text", stream: "error", text: stripANSI(event.text), rev: 0 }); break;
    case "image": cell.items.push({ type: "image", src: event.src, rev: 0 }); break;
    case "html": cell.items.push({ type: "html", html: event.html, rev: 0 }); break;
    case "input": cell.prompt = event.text || ""; break;
    case "skipped": cell.status = "skipped"; cell.skipped = event.text; break;
    case "done": cell.status = event.ok ? "done" : "error"; cell.seconds = event.seconds; cell.prompt = null; break;
  }
}

// MARK: HTML results — each runs in its own sandboxed frame, which can't reach the note or the app.

const frames = new Map();
const FRAME_SCRIPT = `<script>(()=>{const post=(m)=>parent.postMessage({memoFrame:m},"*");
const size=()=>post({height:Math.ceil(Math.max(document.body?document.body.getBoundingClientRect().bottom+(parseFloat(getComputedStyle(document.body).marginBottom)||0):0,20))});
const show=(v)=>{if(typeof v==="string")return v;if(v instanceof Error)return v.stack&&v.stack.includes(v.message)?v.stack:String(v);try{return JSON.stringify(v)??String(v)}catch{return String(v)}};
for(const k of["log","info","warn","error","debug"]){const f=console[k];console[k]=(...a)=>{f.apply(console,a);post({log:a.map(show).join(" ")+"\\n",error:k==="error"})}}
addEventListener("error",(e)=>post({log:(e.message||"Could not load "+(e.target&&(e.target.src||e.target.href)||"a file"))+"\\n",error:true}),true);
addEventListener("unhandledrejection",(e)=>post({log:show(e.reason)+"\\n",error:true}));
addEventListener("load",size);addEventListener("DOMContentLoaded",()=>{size();new ResizeObserver(size).observe(document.body)});})()<\/script>`;

let frameTheme = { dark: false, base: "memo://files/" };
export function setFrameTheme(theme) { frameTheme = { ...frameTheme, ...theme }; }

/** CSS blocks that were run in this note; every HTML block gets them. */
export const sessionCSS = new Map();

function frameDocument(html, styled) {
  // A page the user wrote keeps a browser's defaults (white page, black text); tables from Python follow the theme.
  const style = styled
    ? `<style>:root{color-scheme:light}body{margin:10px;font:14px -apple-system,sans-serif;background:#fff;color:#1d1d1f}</style>`
    : `<style>:root{color-scheme:${frameTheme.dark ? "dark" : "light"}}body{margin:4px 0;font:13px -apple-system,sans-serif;color:${frameTheme.dark ? "#dcdce0" : "#1d1d1f"};background:transparent}table{border-collapse:collapse;border:none}th,td{padding:4px 10px;text-align:right;border:none;border-bottom:1px solid ${frameTheme.dark ? "#48484c" : "#e0e0e4"}}</style>`;
  const css = styled ? [...sessionCSS.values()].map((c) => `<style>${c.replace(/<\/style/gi, "<\\/style")}</style>`).join("") : "";
  const head = `<meta charset="utf-8"><base href="${frameTheme.base}" target="_blank">${style}${css}${FRAME_SCRIPT}`;
  const doctype = /^\s*<!doctype[^>]*>/i.exec(html)?.[0] || "<!doctype html>";
  const rest = html.replace(/^\s*<!doctype[^>]*>/i, "");
  return /<head[^>]*>/i.test(rest) ? doctype + rest.replace(/<head[^>]*>/i, (m) => m + head) : doctype + head + rest;
}

/** WebKit hides the details of errors in a sandboxed page. Spelling mistakes can still be found by reading the scripts. */
function scriptProblem(html) {
  const page = new DOMParser().parseFromString(html, "text/html");
  for (const script of page.querySelectorAll("script:not([src])")) {
    if (script.type && !/javascript|ecmascript/i.test(script.type)) continue;
    try { new Function(script.textContent); } catch (e) { return `${e.name}: ${e.message}\n`; }
  }
  return "A script on this page stopped with an error. To see which, wrap its code in: try { … } catch (e) { console.log(e) }\n";
}

window.addEventListener("message", (event) => {
  const message = event.data?.memoFrame;
  if (!message) return;
  for (const [frame, { cell, item }] of frames) {
    if (!frame.isConnected) { frames.delete(frame); continue; }
    if (frame.contentWindow != event.source) continue;
    if (typeof message.height == "number") {
      item.height = Math.min(Math.max(message.height, 20), 3000);
      frame.style.height = item.height + "px";
      frame.dispatchEvent(new CustomEvent("memo-resize", { bubbles: true }));
    }
    if (typeof message.log == "string" && item.live) {
      if (/^Script error\.?\n$/.test(message.log)) message.log = scriptProblem(item.html);
      applyEvent(cell, { type: "stream", stream: message.error ? "stderr" : "stdout", text: message.log.slice(0, 5000) });
      frame.dispatchEvent(new CustomEvent("memo-output", { bubbles: true }));
    }
  }
});

// MARK: drawing

function itemDOM(cell, item) {
  if (item.type == "image") {
    const img = document.createElement("img");
    img.className = "memo-output-image";
    img.src = item.src;
    return img;
  }
  if (item.type == "html") {
    const frame = document.createElement("iframe");
    frame.className = "memo-output-frame" + (item.live ? " live" : "");
    frame.setAttribute("sandbox", "allow-scripts allow-forms allow-popups");
    frame.setAttribute("srcdoc", frameDocument(item.html, item.live));
    frame.style.height = (item.height || 60) + "px";
    frames.set(frame, { cell, item });
    return frame;
  }
  const pre = document.createElement("pre");
  pre.className = "memo-output-text " + item.stream;
  pre.textContent = item.text.replace(/\n$/, "");
  return pre;
}

const STATUS = { queued: "Waiting…", running: "Running…" };

/** Draws a cell's output into `dom`, keeping pieces that haven't changed (so web pages don't reload). */
export function drawOutput(dom, cell) {
  let body = dom.querySelector(":scope > .memo-output-body");
  if (!body) {
    dom.className = "memo-output";
    dom.contentEditable = "false";
    body = dom.appendChild(document.createElement("div"));
    body.className = "memo-output-body";
    const foot = dom.appendChild(document.createElement("div"));
    foot.className = "memo-output-foot";
  }
  cell.items.forEach((item, i) => {
    const old = body.children[i];
    if (old && old.memoItem == item && old.memoRev == item.rev) return;
    const fresh = itemDOM(cell, item);
    fresh.memoItem = item;
    fresh.memoRev = item.rev;
    if (old) body.replaceChild(fresh, old); else body.appendChild(fresh);
    if (fresh.tagName == "PRE") fresh.scrollTop = fresh.scrollHeight;
  });
  while (body.children.length > cell.items.length) body.lastChild.remove();

  const busy = cell.status == "queued" || cell.status == "running";
  dom.classList.toggle("busy", busy);
  dom.classList.toggle("failed", cell.status == "error");
  const asking = cell.status == "running" && (cell.prompt != null || cell.wantsInput);
  let ask = dom.querySelector(":scope > .memo-output-ask");
  if (asking && !ask) {
    ask = document.createElement("form");
    ask.className = "memo-output-ask";
    const input = document.createElement("input");
    input.type = "text";
    input.autocomplete = "off";
    input.spellcheck = false;
    ask.append(input);
    ask.addEventListener("submit", (e) => {
      e.preventDefault();
      send("stdin", { cell: cell.id, text: input.value });
      applyEvent(cell, { type: "stream", stream: "stdout", text: (cell.prompt || "") + input.value + "\n" });
      cell.prompt = null;
      input.value = "";
      dom.dispatchEvent(new CustomEvent("memo-output", { bubbles: true }));
    });
    dom.insertBefore(ask, dom.querySelector(":scope > .memo-output-foot"));
    if (cell.prompt != null) setTimeout(() => input.focus(), 0);
  } else if (!asking && ask) { ask.remove(); ask = null; }
  if (ask) ask.firstChild.placeholder = cell.prompt || "Type input for the program, then press Return";

  const foot = dom.querySelector(":scope > .memo-output-foot");
  const took = cell.seconds == null ? "" : cell.seconds < 10 ? `${cell.seconds.toFixed(2)} s` : `${Math.round(cell.seconds)} s`;
  const note = STATUS[cell.status] || cell.skipped || (cell.status == "error" ? "Stopped with an error" : cell.items.length ? "" : "Done, nothing to show");
  foot.replaceChildren();
  const label = foot.appendChild(document.createElement("span"));
  label.textContent = [note, took].filter(Boolean).join(" · ");
  const space = foot.appendChild(document.createElement("span"));
  space.className = "grow";
  const text = cell.items.filter((i) => i.type == "text").map((i) => i.text).join("");
  if (text) foot.appendChild(button("Copy", () => send("copy", { text })));
  if (!busy) foot.appendChild(button("Clear", () => dom.dispatchEvent(new CustomEvent("memo-clear", { bubbles: true, detail: cell.id }))));
}

function button(label, action) {
  const b = document.createElement("button");
  b.type = "button";
  b.textContent = label;
  b.addEventListener("mousedown", (e) => e.preventDefault());
  b.addEventListener("click", action);
  return b;
}

/** The output as HTML for the PDF, without its buttons. */
export function outputHTML(cell) {
  if (!cell.items.length) return "";
  const dom = document.createElement("div");
  dom.className = "memo-output";
  const dark = frameTheme.dark;
  frameTheme.dark = false;
  for (const item of cell.items) dom.appendChild(itemDOM(cell, item));
  frameTheme.dark = dark;
  for (const frame of dom.querySelectorAll("iframe")) frames.delete(frame);
  return dom.outerHTML;
}
