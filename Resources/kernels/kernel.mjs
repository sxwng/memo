// Memo's JavaScript and TypeScript sessions: run code blocks one after another in this Node process. See PROTOCOL.md.
// Blocks go through the inspector's REPL mode, as in a browser console, so const and let can be run again
// and await works at the top level.
import { Session } from "node:inspector";
import module, { createRequire } from "node:module";
import { readFileSync, writeFileSync, writeSync, readSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import util from "node:util";

const { MEMO_TOKEN: token, MEMO_DIR: folder } = process.env;
delete process.env.MEMO_TOKEN; delete process.env.MEMO_DIR;
const RS = "\x1e";
let count = 0;
const typed = process.argv[2] == "typescript";

const writeAll = (fd, text) => {
  const data = Buffer.from(text);
  for (let at = 0; at < data.length;) {
    try { at += writeSync(fd, data, at); } catch (e) { if (e.code != "EAGAIN") throw e; pause(5); }
  }
};
const pause = (ms) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
// Synchronous writes keep output in order and let it appear while a long loop is still running.
for (const [stream, fd] of [[process.stdout, 1], [process.stderr, 2]]) {
  stream.write = (chunk, encoding, done) => {
    writeAll(fd, typeof chunk == "string" ? chunk : Buffer.from(chunk).toString("utf8"));
    const callback = typeof encoding == "function" ? encoding : done;
    if (callback) queueMicrotask(callback);
    return true;
  };
}
const frame = (kind, argument = "") => writeAll(1, `${RS}${token}\t${kind}\t${argument}${RS}`);
const send = (kind, text) => {
  const path = join(folder, `js${++count}`);
  writeFileSync(path, text);
  frame(kind, path);
};

const here = join(process.cwd(), "note.js");
const require = createRequire(here);
globalThis.require = require;
globalThis.module = { exports: {} };
globalThis.exports = globalThis.module.exports;
globalThis.__dirname = process.cwd();
globalThis.prompt = (message = "") => {
  send("input", String(message));
  const bytes = [], one = Buffer.alloc(1);
  for (;;) {
    let n = 0;
    try { n = readSync(0, one, 0, 1); } catch (e) { if (e.code == "EAGAIN") { pause(30); continue; } if (e.code == "EOF") return null; throw e; }
    if (!n) return null;
    if (one[0] == 10) return Buffer.from(bytes).toString("utf8");
    bytes.push(one[0]);
  }
};
globalThis.alert = (message) => console.log(String(message));

const load = async (name) => {
  const id = String(name);
  if (/^(node|data|https?|file):/.test(id)) return import(id);
  if (/^\.{0,2}\//.test(id)) return import(new URL(id, pathToFileURL(here)).href);
  try { return await import(id); } catch (first) {
    let path;
    try { path = require.resolve(id); } catch { throw new Error(`Cannot find the package "${id}". Install it with npm in the note's folder, or globally with npm install -g ${id}.`); }
    return import(path.startsWith("/") ? pathToFileURL(path).href : path);
  }
};
const tools = { load, show: (value) => send("result", util.inspect(value, { depth: 4, maxArrayLength: 200 })), explain };
Object.defineProperty(globalThis, "__memo", { value: tools, enumerable: false });

function explain(error) {
  if (!(error instanceof Error) && !(error && error.stack)) return "Uncaught " + util.inspect(error);
  const lines = String(error.stack).split("\n").filter((l) => !/node:|kernel\.mjs|at new Promise \(<anonymous>\)/.test(l));
  const text = lines.join("\n").replace(/<anonymous>:(\d+):(\d+)/g, (_, line, column) => `line ${ownLine(+line, +column)}`);
  return text.includes(error.message) ? text : `${error.name}: ${error.message}\n${text}`;
}

/** Where a line of the JavaScript that ran is in the block. They differ only for TypeScript that adds code, such as enum. */
let lines = null;
const ownLine = (line, column = 1) => { const at = lines?.findEntry(line - 1, column - 1)?.originalLine; return at == null ? line : at + 1; };

/** Takes the types out, as Node does for .ts files. They aren't checked. */
function withoutTypes(code) {
  lines = null;
  const strip = module.stripTypeScriptTypes;
  if (!strip) throw Object.assign(new Error(), { stack: "", memo: `TypeScript blocks need Node.js 22.13 or later. This is ${process.version}.` });
  try { return strip(code, { mode: "strip" }); } catch (e) {
    if (e.code != "ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX") throw mistake(e, code);
  }
  try {
    const made = strip(code, { mode: "transform", sourceMap: true }), map = /\n*\/\/# sourceMappingURL=data:application\/json;base64,(\S+)\s*$/.exec(made);
    if (map) lines = new module.SourceMap(JSON.parse(Buffer.from(map[1], "base64").toString()));
    return map ? made.slice(0, map.index) : made;
  } catch (e) { throw mistake(e, code); }
}
function mistake(e, code) {
  const line = +(/^[^\n]*:(\d+)\n/.exec(String(e.stack))?.[1] ?? 0), source = code.split("\n")[line - 1];
  return Object.assign(e, { memo: `SyntaxError: ${e.message}` + (source != null ? `\n    line ${line}: ${source.trim()}` : "") });
}

/** Turns import statements into awaits, since a block isn't a module file. Keeps the line count. */
function imports(code) {
  const lines = (s) => "\n".repeat((s.match(/\n/g) || []).length);
  return code
    .replace(/^([ \t]*)import\s+([\w$*{}\s,]+?)\s+from\s*(["'][^"'\n]+["'])(?:\s+with\s*\{[^}]*\})?[ \t]*;?/gm, (all, indent, what, from) => {
      const names = /\{([\s\S]*)\}/.exec(what), space = /\*\s*as\s+([\w$]+)/.exec(what), main = /^([\w$]+)/.exec(what.trim());
      const parts = [];
      if (main) parts.push(`default: ${main[1]}`);
      if (names) for (const n of names[1].split(",")) { const m = /^\s*([\w$]+)(?:\s+as\s+([\w$]+))?\s*$/.exec(n); if (m) parts.push(m[2] ? `${m[1]}: ${m[2]}` : m[1]); }
      const loaded = `await __memo.load(${from})`;
      const made = [space && `const ${space[1]} = ${loaded};`, parts.length && `const { ${parts.join(", ")} } = ${loaded};`].filter(Boolean).join(" ");
      return made ? indent + made + lines(all) : all;
    })
    .replace(/^([ \t]*)import\s*(["'][^"'\n]+["'])[ \t]*;?/gm, "$1await __memo.load($2);")
    .replace(/(^|[^.\w$"'`])import\s*\(/g, "$1__memo.load(")
    .replace(/^([ \t]*)export\s+default\s+/gm, "$1")
    .replace(/^([ \t]*)export\s+(?=(?:const|let|var|function|class|async)\b)/gm, "$1");
}

const session = new Session();
session.connect();
const post = (method, params) => new Promise((ok, fail) => session.post(method, params, (e, r) => (e ? fail(Object.assign(new Error(e.message), e)) : ok(r))));

let stop = null;
process.on("SIGINT", () => stop?.());
process.on("uncaughtException", (e) => send("error", explain(e)));
process.on("unhandledRejection", (e) => send("error", explain(e)));

async function run(code) {
  const source = imports(typed ? withoutTypes(code) : code);
  const stopped = new Promise((ok) => { stop = () => ok("stopped"); });
  const answer = await Promise.race([stopped, post("Runtime.evaluate", { expression: source, replMode: true, awaitPromise: true, generatePreview: false, userGesture: false })]);
  stop = null;
  if (answer == "stopped") { send("error", "Stopped."); return false; }
  const { result, exceptionDetails } = answer;
  if (exceptionDetails) {
    const thrown = exceptionDetails.exception, line = ownLine(exceptionDetails.lineNumber + 1, exceptionDetails.columnNumber + 1);
    if (thrown?.subtype == "error" && !/^(SyntaxError)/.test(thrown.className || "")) {
      const text = await post("Runtime.callFunctionOn", { objectId: thrown.objectId, functionDeclaration: "function () { return __memo.explain(this); }", returnByValue: true });
      send("error", text.result.value);
    } else {
      const text = thrown?.description?.split("\n")[0] ?? `Uncaught ${JSON.stringify(thrown?.value)}`;
      const source = code.split("\n")[line - 1];
      send("error", thrown?.subtype == "error" && source != null ? `${text}\n    line ${line}: ${source.trim()}` : text);
    }
    return false;
  }
  // Show the last line's value, unless the block ends with a loop, a function or another { } statement.
  if (result.type != "undefined" && !/[};]\s*$/.test(code.replace(/\/\/.*$|\/\*[\s\S]*?\*\//gm, "")) ) {
    if (result.objectId) await post("Runtime.callFunctionOn", { objectId: result.objectId, functionDeclaration: "function () { __memo.show(this); }" });
    else send("result", result.type == "string" ? util.inspect(result.value) : result.unserializableValue ?? result.description ?? String(result.value));
  }
  return true;
}

let pending = "", busy = false;
process.stdin.setEncoding("utf8");
process.stdin.on("data", async (data) => {
  pending += data;
  if (busy) return;
  busy = true;
  for (let end; (end = pending.indexOf("\n")) >= 0;) {
    const line = pending.slice(0, end);
    pending = pending.slice(end + 1);
    const start = `${RS}${token}\trun\t`;
    if (!line.startsWith(start)) continue;
    let ok = false;
    try { ok = await run(readFileSync(line.slice(start.length), "utf8")); } catch (e) { send("error", e?.memo ?? explain(e)); }
    writeAll(2, `${RS}${token}\tdone\t${RS}`);
    frame("done", ok ? "ok" : "error");
  }
  busy = false;
});
process.stdin.on("end", () => process.exit(0));
