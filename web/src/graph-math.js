// The math behind graph blocks: reads each line, works out what kind of thing it draws, and computes its points.
// No drawing here; graph-draw.js does that.

const factorial = (n) => {
  if (n < 0 || n > 170) return NaN;
  if (Number.isInteger(n)) { let p = 1; for (let i = 2; i <= n; i++) p *= i; return p; }
  // Lanczos' approximation of gamma(n + 1)
  const g = [676.5203681218851, -1259.1392167224028, 771.32342877765313, -176.61502916214059, 12.507343278686905, -0.13857109526572012, 9.9843695780195716e-6, 1.5056327351493116e-7];
  let a = 0.99999999999980993;
  g.forEach((c, i) => { a += c / (n + i + 1); });
  const t = n + 7.5;
  return Math.sqrt(2 * Math.PI) * t ** (n + 0.5) * Math.exp(-t) * a;
};
const mod = (a, b) => a - b * Math.floor(a / b);
/** name → [fewest arguments, most arguments, function] */
const FUNCTIONS = {
  sin: [1, 1, Math.sin], cos: [1, 1, Math.cos], tan: [1, 1, Math.tan],
  sec: [1, 1, (x) => 1 / Math.cos(x)], csc: [1, 1, (x) => 1 / Math.sin(x)], cot: [1, 1, (x) => 1 / Math.tan(x)],
  asin: [1, 1, Math.asin], acos: [1, 1, Math.acos], atan: [1, 2, (y, x) => (x === undefined ? Math.atan(y) : Math.atan2(y, x))],
  arcsin: [1, 1, Math.asin], arccos: [1, 1, Math.acos], arctan: [1, 2, (y, x) => (x === undefined ? Math.atan(y) : Math.atan2(y, x))],
  sinh: [1, 1, Math.sinh], cosh: [1, 1, Math.cosh], tanh: [1, 1, Math.tanh],
  exp: [1, 1, Math.exp], ln: [1, 1, Math.log], log: [1, 2, (x, b) => (b === undefined ? Math.log10(x) : Math.log(x) / Math.log(b))],
  sqrt: [1, 1, Math.sqrt], cbrt: [1, 1, Math.cbrt], abs: [1, 1, Math.abs], sign: [1, 1, Math.sign],
  floor: [1, 1, Math.floor], ceil: [1, 1, Math.ceil], round: [1, 1, Math.round],
  min: [1, 9, Math.min], max: [1, 9, Math.max], mod: [2, 2, mod],
};
const INVERSE = { sin: "asin", cos: "acos", tan: "atan" };
const CONSTANTS = { pi: Math.PI, "π": Math.PI, e: Math.E, tau: 2 * Math.PI, "τ": 2 * Math.PI };
/** What a graph can be drawn over. They can't be given a value. */
const FREE = new Set(["x", "y", "z", "r", "t", "u", "v", "theta"]);
export const COLORS = ["blue", "red", "green", "purple", "orange", "teal", "gray"];

class GraphError extends Error {
  constructor(message, missing = null) { super(message); this.missing = missing; }
}
const fail = (message, missing) => { throw new GraphError(message, missing); };

// MARK: reading

/** Other ways to write a sign. */
export const SIGNS = { "≤": "<=", "≥": ">=", "×": "*", "·": "*", "÷": "/", "−": "-", "**": "^" };

/** Splits text into tokens. Letters that aren't a known name are separate variables: ax is a times x. */
function tokenize(text, names) {
  const known = [...Object.keys(FUNCTIONS), ...Object.keys(CONSTANTS), "theta", ...names].sort((a, b) => b.length - a.length);
  const out = [];
  let i = 0;
  while (i < text.length) {
    const rest = text.slice(i), c = text[i];
    let m;
    if (/\s/.test(c)) { i++; continue; }
    if ((m = /^(\d+\.?\d*|\.\d+)(e[+-]?\d+(?![\w.]))?/i.exec(rest))) { out.push({ type: "number", value: Number(m[0]) }); i += m[0].length; continue; }
    if (c == "θ") { out.push({ type: "name", value: "theta" }); i++; continue; }
    if ((m = /^[\p{L}]/u.exec(rest))) {
      const name = known.find((k) => rest.startsWith(k) && !(/_$/.test(k))) || m[0];
      let whole = name;
      const sub = /^_(\{?)(\w+)\}?/.exec(rest.slice(name.length));
      if (name == "log" && sub) { out.push({ type: "name", value: "log", base: /^\d+$/.test(sub[2]) ? Number(sub[2]) : sub[2] }); i += name.length + sub[0].length; continue; }
      if (!name.includes("_") && sub && !FUNCTIONS[name]) { whole = `${name}_${sub[2]}`; i += sub[0].length; }
      i += name.length;
      const primes = /^['′]+/.exec(text.slice(i))?.[0] || "";
      i += primes.length;
      out.push({ type: "name", value: whole, primes: primes.length });
      continue;
    }
    if ((m = /^(<=|>=|\*\*|[-+*/^()|,=<>!{}:≤≥×·÷−])/.exec(rest))) {
      out.push({ type: "op", value: SIGNS[m[0]] || m[0] });
      i += m[0].length;
      continue;
    }
    fail(`“${c}” can't be used here`);
  }
  return out;
}

/** Reads tokens into a tree: {op, ...}. */
function parse(text, names) {
  const tokens = tokenize(text, names);
  let i = 0, bars = 0;
  const peek = (value) => tokens[i]?.type == "op" && tokens[i].value == value;
  const take = (value) => (peek(value) ? (i++, true) : false);
  const need = (value) => { if (!take(value)) fail(tokens[i] ? `Expected “${value}” before “${tokens[i].value}”` : `Missing “${value}” at the end`); };

  const sum = () => {
    let left = product();
    for (;;) {
      if (take("+")) left = { op: "+", a: left, b: product() };
      else if (take("-")) left = { op: "-", a: left, b: product() };
      else return left;
    }
  };
  const startsValue = () => {
    const t = tokens[i];
    return t && (t.type != "op" || t.value == "(" || (t.value == "|" && !bars));
  };
  const product = () => {
    let left = unary();
    for (;;) {
      if (take("*")) left = { op: "*", a: left, b: unary() };
      else if (take("/")) left = { op: "/", a: left, b: unary() };
      else if (startsValue()) left = { op: "*", a: left, b: power() };
      else return left;
    }
  };
  const unary = () => (take("-") ? { op: "neg", a: unary() } : take("+") ? unary() : power());
  const power = () => {
    const base = value();
    return take("^") ? { op: "^", a: base, b: unary() } : base;
  };
  const list = (close) => {
    const outer = bars;
    bars = 0;
    const items = [sum()];
    while (take(",")) items.push(sum());
    need(close);
    bars = outer;
    return items;
  };
  const value = () => {
    let out = atom();
    while (take("!")) out = { op: "call", run: factorial, args: [out] };
    return out;
  };
  const atom = () => {
    const token = tokens[i++];
    if (!token) fail("Something is missing at the end");
    if (token.type == "number") return { op: "number", value: token.value };
    if (token.value == "(") {
      const items = list(")");
      return items.length == 1 ? items[0] : { op: "tuple", items };
    }
    if (token.value == "|") {
      bars++;
      const inside = sum();
      bars--;
      need("|");
      return { op: "call", run: Math.abs, args: [inside] };
    }
    if (token.type != "name") fail(`“${token.value}” is in the wrong place`);
    const name = token.value, builtin = FUNCTIONS[name];
    if (!builtin) {
      // A name before ( is a function only if it was defined as one; otherwise a(x + 1) multiplies.
      if (peek("(") && (names.functions?.has(name) || token.primes)) { i++; return { op: "use", name, primes: token.primes || 0, args: list(")") }; }
      if (token.primes) fail(`${name}' needs parentheses, like ${name}'(x)`);
      return { op: "name", name };
    }
    let raised = null, run = builtin;
    if (take("^")) {
      raised = unaryPower();
      if (raised.op == "neg" && raised.a.value == 1 && INVERSE[name]) { run = FUNCTIONS[INVERSE[name]]; raised = null; }
    }
    let args;
    if (take("(")) args = list(")");
    else { // sin 2x, ln x
      if (!startsValue()) fail(`${name} needs something in parentheses, like ${name}(x)`);
      let arg = power();
      while (tokens[i] && tokens[i].type != "op") arg = { op: "*", a: arg, b: power() };
      args = [arg];
    }
    if (token.base != null) args.push(typeof token.base == "number" ? { op: "number", value: token.base } : { op: "name", name: token.base });
    if (args.length < run[0] || args.length > run[1]) fail(`${name} takes ${run[0] == run[1] ? run[0] : `${run[0]} to ${run[1]}`} value${run[1] == 1 ? "" : "s"}`);
    const call = { op: "call", run: run[2], args };
    return raised ? { op: "^", a: call, b: raised } : call;
  };
  const unaryPower = () => (take("-") ? { op: "neg", a: atom() } : atom());

  /** a < x <= b, or y = x^2: the sides, and the signs between them. */
  const sides = [sum()], signs = [];
  while (tokens[i]?.type == "op" && ["=", "<", ">", "<=", ">="].includes(tokens[i].value)) { signs.push(tokens[i++].value); sides.push(sum()); }
  if (i < tokens.length) fail(`“${tokens[i].value}” is in the wrong place`);
  return { sides, signs };
}

// MARK: evaluating

/** An odd root of a negative number is real: x^(1/3) at -8 is -2. */
function oddRoot(node) {
  const n = node.op == "neg" ? node.a : node;
  return n.op == "/" && n.a.op == "number" && n.b.op == "number" && Number.isInteger(n.a.value) && Number.isInteger(n.b.value) && n.b.value % 2 == 1
    ? { even: n.a.value % 2 == 0 } : null;
}

/**
 * Turns a tree into a function of {x, y, z, ...}. Values of sliders are looked up when it runs, so moving one needs
 * no new compiling. `free` collects which of x, y, z, … it uses.
 */
function compile(node, scope, local = new Set(), free = new Set(), inside = []) {
  const go = (n) => compile(n, scope, local, free, inside);
  switch (node.op) {
    case "number": { const { value } = node; return () => value; }
    case "tuple": return fail("A point can't be used inside a calculation");
    case "neg": { const a = go(node.a); return (s) => -a(s); }
    case "+": { const a = go(node.a), b = go(node.b); return (s) => a(s) + b(s); }
    case "-": { const a = go(node.a), b = go(node.b); return (s) => a(s) - b(s); }
    case "*": { const a = go(node.a), b = go(node.b); return (s) => a(s) * b(s); }
    case "/": { const a = go(node.a), b = go(node.b); return (s) => a(s) / b(s); }
    case "^": {
      const a = go(node.a), b = go(node.b), odd = oddRoot(node.b);
      if (odd) return (s) => { const v = a(s), p = Math.abs(v) ** b(s); return v < 0 && !odd.even ? -p : p; };
      if (node.b.op == "number" && node.b.value == 2) return (s) => { const v = a(s); return v * v; };
      return (s) => a(s) ** b(s);
    }
    case "call": {
      const args = node.args.map(go), { run } = node;
      if (args.length == 1) { const [a] = args; return (s) => run(a(s)); }
      return (s) => run(...args.map((a) => a(s)));
    }
    case "name": {
      const { name } = node;
      if (local.has(name)) return (s) => s[name];
      if (FREE.has(name)) { free.add(name); return (s) => s[name]; }
      if (name in CONSTANTS && !(name in scope.values)) { const value = CONSTANTS[name]; return () => value; }
      if (scope.broken.has(name)) fail(`${name} has a mistake in it`);
      if (!(name in scope.values)) {
        if (scope.functions.has(name)) fail(`${name} is a function. Write ${name}(x)`);
        fail(`${name} has no value yet`, name);
      }
      const { values } = scope;
      return () => values[name];
    }
    case "use": {
      const made = scope.functions.get(node.name);
      if (!made) fail(`${node.name} isn't a function here. Add a line like ${node.name}(x) = x^2`);
      if (inside.includes(node.name)) fail(`${node.name} is defined by itself`);
      if (node.args.length != made.params.length) fail(`${node.name} takes ${made.params.length} value${made.params.length == 1 ? "" : "s"}`);
      if (node.primes && made.params.length != 1) fail("Only a function of one variable can have a ' here");
      const args = node.args.map(go), { params } = made;
      const body = compile(made.tree, scope, new Set(params), free, [...inside, node.name]);
      let run = params.length == 1 ? ((p) => (s, a) => body({ ...s, [p]: a }))(params[0]) : null;
      if (!run) return (s) => { const t = { ...s }; params.forEach((p, n) => { t[p] = args[n](s); }); return body(t); };
      for (let n = 0; n < node.primes; n++) {
        const f = run, step = 10 ** (-4 + n); // wider each time, or rounding errors take over
        run = (s, a) => { const h = step * Math.max(1, Math.abs(a)); return (f(s, a + h) - f(s, a - h)) / (2 * h); };
      }
      const [a] = args;
      return (s) => run(s, a(s));
    }
  }
  return fail("This can't be read");
}

const COMPARE = { "<": (a, b) => a < b, ">": (a, b) => a > b, "<=": (a, b) => a <= b, ">=": (a, b) => a >= b, "=": (a, b) => a == b };

/** Reads {0 < x < 5, y > 0} after an expression: a test for where it is drawn, and the range of t, theta, u and v. */
function conditions(text, names, scope, free) {
  const tests = [], ranges = {};
  for (const part of text.split(",").filter((p) => p.trim())) {
    const { sides, signs } = parse(part, names);
    if (!signs.length) fail(`“${part.trim()}” isn't a condition. Try something like 0 < x < 5`);
    const own = new Set(), runs = sides.map((s) => compile(s, scope, new Set(), own));
    own.forEach((n) => free.add(n));
    const [name] = own;
    if (own.size == 1 && ["t", "theta", "u", "v"].includes(name)) {
      const range = (ranges[name] ||= {});
      sides.forEach((side, n) => {
        if (side.op != "name" || side.name != name) return;
        const before = n > 0 && runs[n - 1], after = n < signs.length && runs[n + 1];
        if (before) range[signs[n - 1][0] == "<" ? "from" : "to"] = before;
        if (after) range[signs[n][0] == "<" ? "to" : "from"] = after;
      });
      continue;
    }
    tests.push((s) => signs.every((sign, n) => COMPARE[sign](runs[n](s), runs[n + 1](s))));
  }
  return { test: tests.length ? (s) => tests.every((t) => t(s)) : null, ranges };
}

// MARK: lines

const DEFINITION = /^\s*([\p{L}](?:\w*))\s*(?:\(([^()]*)\))?\s*=(?!=)/u;
const NUMBER = "[-−+]?(?:\\d+\\.?\\d*|\\.\\d+)(?:e[+-]?\\d+)?";
const SLIDER = new RegExp(`^\\s*(${NUMBER})\\s*(?:\\[\\s*(${NUMBER})\\s*,\\s*(${NUMBER})\\s*(?:,\\s*(${NUMBER})\\s*)?\\])?\\s*$`, "i");
const number = (s) => Number(s.replace("−", "-"));

export const DEFAULT_VIEW = { mode: null, x: [-10, 10], y: [-6, 6], z: [-5, 5], free: false, turn: 35, tilt: 25, height: 340 };
/** The first view of a kind. In 3D all sides are the same length, so a ball looks like one. */
export const defaultView = (mode, height = DEFAULT_VIEW.height) => ({ ...DEFAULT_VIEW, ...(mode == "3d" ? { x: [-5, 5], y: [-5, 5] } : {}), mode, height });

/** "view: 2d  x -10 10  y -6 6" — where the graph is looking. Kept in the note with the graph. */
function parseView(text) {
  const words = text.replace(/^\s*view\s*:?/i, "").trim().split(/[\s,]+/), view = words.some((w) => /^3d$/i.test(w)) ? defaultView("3d") : { ...DEFAULT_VIEW };
  const read = (n) => { const v = Number(words[n]); return Number.isFinite(v) ? v : null; };
  for (let n = 0; n < words.length; n++) {
    const word = words[n].toLowerCase();
    if (word == "2d" || word == "3d") view.mode = word;
    else if (word == "free") view.free = true;
    else if ("xyz".includes(word) && word) { const a = read(n + 1), b = read(n + 2); if (a != null && b != null && a < b) { view[word] = [a, b]; n += 2; } }
    else if (["turn", "tilt", "height"].includes(word)) { const a = read(n + 1); if (a != null) { view[word] = a; n++; } }
  }
  view.tilt = Math.max(-90, Math.min(90, view.tilt));
  view.height = Math.max(160, Math.min(900, view.height));
  return view;
}
const short = (n) => String(Number(n.toPrecision(5)));
function formatView(view) {
  const range = (name) => `${name} ${view[name].map(short).join(" ")}`;
  const parts = [view.mode || "2d", range("x"), range("y")];
  if (view.mode == "3d") parts.push(range("z"), `turn ${short(view.turn)}`, `tilt ${short(view.tilt)}`);
  else if (view.free) parts.push("free");
  if (view.height != DEFAULT_VIEW.height) parts.push(`height ${short(view.height)}`);
  return `view: ${parts.join("  ")}`;
}

/** Takes "#red #hidden" off the end of a line. */
export function splitTags(line) {
  let text = line, color = null, hidden = false;
  for (let m; (m = /\s*#([a-z]+)\s*$/i.exec(text));) {
    const tag = m[1].toLowerCase();
    if (tag == "hidden") hidden = true; else if (COLORS.includes(tag)) color = tag; else break;
    text = text.slice(0, m.index);
  }
  return { text: text.trimEnd(), color, hidden };
}
const joinTags = ({ text, color, hidden }) => text.trimEnd() + (color ? ` #${color}` : "") + (hidden ? " #hidden" : "");

/** A block's text as the lines a person edits, and the view. */
export function splitGraph(source) {
  let view = null;
  const lines = [];
  for (const line of source.split("\n")) {
    if (/^\s*view\s*:/i.test(line)) view = parseView(line);
    else if (line.trim()) lines.push(splitTags(line));
  }
  return { lines, view };
}
export const joinGraph = (lines, view) => [...lines.filter((l) => l.text.trim()).map(joinTags), ...(view ? [formatView(view)] : [])].join("\n");

/**
 * Works out every line. Returns {items, values, mode}: each item has its `kind` and what it needs to be drawn, or an
 * `error` (and `missing`, the name of a variable that would fix it).
 */
export function readGraph(lines, view = null) {
  const values = Object.create(null), functions = new Map(), broken = new Set(), names = new Set();
  names.functions = new Set();
  const scope = { values, functions, broken };
  const items = lines.map((line, index) => ({ ...splitTags(line.text ?? ""), ...line, index, kind: null, error: null, missing: null }));

  // Definitions first: a line may use what a later one defines.
  const computed = [];
  for (const item of items) {
    if (/^\s*(\/\/|$)/.test(item.text)) { item.kind = "note"; continue; }
    const m = DEFINITION.exec(item.text);
    if (!m) continue;
    const [all, name, params] = m, rest = item.text.slice(all.length);
    if (params != null) {
      if (FREE.has(name) || FUNCTIONS[name] || name in CONSTANTS) continue; // x(…) = is an equation
      const list = params.split(",").map((p) => p.trim().replace("θ", "theta"));
      if (!list.every((p) => /^[\p{L}]\w*$/u.test(p))) continue;
      names.add(name); names.functions.add(name);
      Object.assign(item, { kind: "function", name, params: list, body: rest });
    } else if (!FREE.has(name) && !FUNCTIONS[name]) {
      if (name in CONSTANTS) { item.error = `${name} already has a value`; item.kind = "value"; continue; }
      if (name.length > 1 && !/[_\d]/.test(name) && /[xyzrt]/.test(name) && name.length == 2) continue; // ax = 2 is an equation
      if (item.kind == null && (name in values || names.has(name))) { item.kind = "value"; item.error = `${name} already has a value`; continue; }
      names.add(name);
      const slider = SLIDER.exec(rest);
      Object.assign(item, { kind: "value", name, body: rest });
      if (slider) {
        const value = number(slider[1]), ranged = slider[2] != null && number(slider[2]) < number(slider[3]);
        item.slider = { value, min: ranged ? number(slider[2]) : Math.min(-10, value), max: ranged ? number(slider[3]) : Math.max(10, value), step: slider[4] ? Math.abs(number(slider[4])) : 0, ranged };
        values[name] = value;
      } else { computed.push(item); values[name] = NaN; }
    }
  }
  const attempt = (item, run) => {
    try { run(); } catch (e) {
      if (!(e instanceof GraphError)) throw e;
      item.error = e.message; item.missing = e.missing;
      if (item.name) broken.add(item.name);
    }
  };
  for (const item of items) {
    if (item.kind != "function") continue;
    attempt(item, () => {
      const cut = cutConditions(item.body), { sides, signs } = parse(cut.text, names);
      if (signs.length) fail("A function has only one =");
      item.tree = sides[0]; item.limits = cut.limits;
      functions.set(item.name, { params: item.params, tree: item.tree });
    });
  }
  // Values made of other values, in whatever order they are written.
  for (const item of computed) {
    attempt(item, () => {
      const { sides, signs } = parse(item.body, names);
      if (signs.length) fail("A value has only one =");
      const free = new Set();
      const run = compile(sides[0], scope, new Set(), free);
      if (free.size) fail(`${item.name} can't depend on ${[...free][0]}. To define a function, write ${item.name}(${[...free][0]}) =`);
      item.needs = namesIn(sides[0], functions);
      item.run = run;
    });
  }
  const settle = () => {
    for (const item of computed) if (item.run) values[item.name] = NaN;
    const waiting = new Set(computed.filter((c) => c.run));
    for (let again = true; again && waiting.size;) {
      again = false;
      for (const item of waiting) if (![...waiting].some((o) => item.needs.has(o.name))) { values[item.name] = item.run({}); waiting.delete(item); again = true; }
    }
    for (const item of waiting) item.error = `${item.name} is defined by itself`;
  };
  settle();

  for (const item of items) {
    if (item.kind == "note" || item.error) continue;
    if (item.kind == "value") continue;
    attempt(item, () => describe(item, names, scope));
  }
  // Only what can be nothing but 3D switches to it: "y" alone is most likely the start of "y = …".
  const wants3d = items.some((i) => i.space == "3d" && !i.error && (/z/.test(i.text) || i.draws == "path" || i.draws == "point" || i.draws == "patch"));
  const mode = view?.mode || (wants3d ? "3d" : "2d");
  for (const item of items) if (!item.error && item.space && item.space != "both" && item.space != mode) item.elsewhere = item.space;
  return { items, values, mode, settle };
}

function namesIn(tree, functions, found = new Set(), seen = new Set()) {
  if (!tree || typeof tree != "object") return found;
  if (tree.op == "name") found.add(tree.name);
  if (tree.op == "use" && !seen.has(tree.name)) { seen.add(tree.name); namesIn(functions.get(tree.name)?.tree, functions, found, seen); }
  for (const part of [tree.a, tree.b, ...(tree.args || []), ...(tree.items || [])]) if (part) namesIn(part, functions, found, seen);
  return found;
}

function cutConditions(text) {
  const limits = [];
  let rest = text;
  for (let m; (m = /\{([^{}]*)\}\s*$/.exec(rest)) && !/[_^]\s*$/.test(rest.slice(0, m.index));) { limits.unshift(m[1]); rest = rest.slice(0, m.index); }
  if (/[{}]/.test(rest.replace(/_\{\w+\}/g, ""))) fail("Conditions in { } go at the end");
  return { text: rest, limits: limits.join(",") };
}

const constant = (n) => () => n;
/** Decides what a line draws, from its shape and the variables in it. */
function describe(item, names, scope) {
  const free = new Set(), limit = new Set();
  const run = (tree) => compile(tree, scope, new Set(), free);
  let cut, sides, signs;
  if (item.kind == "function") {
    const { params } = item, used = params.length;
    if (used > 2) return; // defined, but there is no way to draw it
    cut = { limits: item.limits };
    const places = used == 1 ? [params[0] == "t" || params[0] == "theta" ? params[0] : "x"] : ["x", "y"];
    const body = compile(item.tree, scope, new Set(params), free, [item.name]);
    const at = used == 1 ? (s) => body({ [params[0]]: s.x }) : (s) => body({ [params[0]]: s.x, [params[1]]: s.y });
    if (free.size) fail(`${[...free][0]} isn't one of the values ${item.name} takes`);
    const { test } = conditions(cut.limits, names, scope, limit);
    Object.assign(item, used == 1 ? { draws: "curve", over: "x", run: at, space: "2d", test } : { draws: "surface", run: at, space: "3d", test });
    void places;
    return;
  }
  cut = cutConditions(item.text);
  ({ sides, signs } = parse(cut.text, names));
  const { test, ranges } = conditions(cut.limits, names, scope, limit);
  item.test = test;
  const range = (name, from, to) => ({ from: ranges[name]?.from || constant(from), to: ranges[name]?.to || constant(to) });

  if (!signs.length && sides[0].op == "tuple") {
    const parts = sides[0].items.map(run), n = parts.length;
    if (n > 3) fail("A point has two or three numbers");
    const extra = [...free].find((f) => !["t", "u", "v"].includes(f));
    if (extra) fail(`A point can't use ${extra}. For a curve, use t`);
    const at = (s) => parts.map((p) => p(s));
    if (free.has("u") || free.has("v")) {
      if (n != 3 || free.has("t")) fail("A surface needs three parts made of u and v");
      Object.assign(item, { kind: "surface", draws: "patch", at, u: range("u", 0, 2 * Math.PI), v: range("v", 0, 2 * Math.PI), space: "3d" });
    } else if (free.has("t")) Object.assign(item, { kind: "curve", draws: "path", at, t: range("t", 0, 2 * Math.PI), space: n == 3 ? "3d" : "both" });
    else Object.assign(item, { kind: "point", draws: "point", at, space: n == 3 ? "3d" : "both" });
    return;
  }
  if (sides.some((s) => s.op == "tuple")) fail("A point stands on its own line, like (2, 3)");

  if (!signs.length) {
    const f = run(sides[0]);
    if (free.has("z")) fail("Write z = … or an equation with z in it");
    if (free.has("theta") && free.size == 1) return void Object.assign(item, { kind: "polar", draws: "polar", run: f, theta: range("theta", 0, 12 * Math.PI), space: "2d" });
    const odd = [...free].find((n) => n != "x" && n != "y");
    if (odd) fail(`Use x here instead of ${odd}`);
    if (!free.size) return void Object.assign(item, { kind: "result", run: f }); // 2 + 3: shows its value
    if (free.has("y")) Object.assign(item, { kind: "surface", draws: "surface", run: f, space: "3d" });
    else Object.assign(item, { kind: "curve", draws: "curve", over: "x", run: f, space: "2d" });
    return;
  }

  const [left, right] = sides;
  if (signs.length == 1 && signs[0] == "=") {
    for (const [side, other] of [[left, right], [right, left]]) {
      if (side.op != "name" || !["y", "x", "z", "r"].includes(side.name)) continue;
      const used = new Set(), f = compile(other, scope, new Set(), used);
      if (used.has(side.name)) continue;
      if (side.name == "r") {
        if ([...used].some((n) => n != "theta")) continue;
        return void Object.assign(item, { kind: "polar", draws: "polar", run: f, theta: range("theta", 0, 12 * Math.PI), space: "2d" });
      }
      if (side.name == "z") {
        const odd = [...used].find((n) => n != "x" && n != "y");
        if (odd) break;
        return void Object.assign(item, { kind: "surface", draws: "surface", run: f, space: "3d" });
      }
      const across = side.name == "y" ? "x" : "y";
      if ([...used].every((n) => n == across)) {
        // A curve in 2D. In 3D the same equation is a wall, which is drawn as an equation.
        Object.assign(item, { kind: "curve", draws: "curve", over: across, run: f, space: "both", implicit: side.name == "y" ? (s) => s.y - f(s) : (s) => s.x - f(s) });
        return;
      }
    }
  }
  const runs = sides.map(run), odd = [...free].find((n) => !"xyz".includes(n));
  if (odd) fail(odd == "theta" || odd == "r" ? "Write polar curves as r = …, with θ on the other side" : `Use x and y here instead of ${odd}`);
  if (!free.size) fail("There is nothing to draw here: no x or y");
  if (signs.every((s) => s == "=")) {
    if (signs.length > 1) fail("Use one = in an equation");
    Object.assign(item, { kind: "equation", draws: "implicit", implicit: (s) => runs[0](s) - runs[1](s), space: free.has("z") ? "3d" : "both" });
    return;
  }
  if (signs.includes("=")) fail("Use either = or < and >, not both");
  if (free.has("z")) fail("Inequalities can only be drawn in 2D, with x and y");
  // Each pair of neighbouring sides is one condition; the area is where all of them hold.
  const pairs = signs.map((sign, n) => ({ strict: sign.length == 1, f: sign[0] == "<" ? (s) => runs[n + 1](s) - runs[n](s) : (s) => runs[n](s) - runs[n + 1](s) }));
  Object.assign(item, { kind: "area", draws: "area", pairs, space: "2d" });
}

// MARK: points in 2D

/**
 * The curve y = f(x) as lines of [x, y], broken where it jumps or isn't defined. `steps` is how many places to look,
 * `tall` the height of the view: a jump is a change that stays big however closely it is looked at.
 */
export function sampleCurve(f, from, to, steps, tall) {
  const lines = [];
  let line = null, px = 0, py = NaN;
  const end = () => { if (line?.length > 1) lines.push(line); line = null; };
  const add = (x, y) => { (line ||= []).push([x, y]); };
  for (let n = 0; n <= steps; n++) {
    const x = from + ((to - from) * n) / steps, y = f(x), ok = Number.isFinite(y);
    if (ok && n && Number.isFinite(py)) {
      let a = px, ya = py, b = x, yb = y, jump = false;
      if (Math.abs(y - py) > tall / 40) {
        for (let k = 0; k < 24; k++) {
          const m = (a + b) / 2, ym = f(m);
          if (!Number.isFinite(ym)) { jump = true; break; }
          if (Math.abs(ym - ya) > Math.abs(yb - ym)) { b = m; yb = ym; } else { a = m; ya = ym; }
        }
        jump ||= Math.abs(yb - ya) > Math.abs(y - py) / 8;
      }
      if (jump) { if (Number.isFinite(ya)) add(a, ya); end(); if (Number.isFinite(yb)) add(b, yb); }
    } else if (n && ok != Number.isFinite(py)) {
      // Finds where it begins or ends, so sqrt(x) reaches the axis.
      let good = ok ? x : px, bad = ok ? px : x;
      for (let k = 0; k < 24; k++) { const m = (good + bad) / 2; if (Number.isFinite(f(m))) good = m; else bad = m; }
      const edge = f(good);
      if (ok) { end(); add(good, edge); } else { add(good, edge); end(); }
    }
    if (ok) add(x, y); else end();
    px = x; py = y;
  }
  end();
  return lines;
}

/** Points along t, as lines of points. */
export function samplePath(at, from, to, steps, wide = Infinity) {
  const lines = [];
  let line = null, last = null;
  for (let n = 0; n <= steps; n++) {
    const p = at(from + ((to - from) * n) / steps);
    if (!p.every(Number.isFinite)) { if (line?.length > 1) lines.push(line); line = last = null; continue; }
    if (last && Math.max(...p.map((v, k) => Math.abs(v - last[k]))) > wide) { if (line?.length > 1) lines.push(line); line = null; }
    (line ||= []).push(p);
    last = p;
  }
  if (line?.length > 1) lines.push(line);
  return lines;
}

/** Where f(x, y) = 0, as short segments [x1, y1, x2, y2], found cell by cell. */
export function sampleZero(f, x, y, columns, rows, test = null) {
  const out = [], dx = (x[1] - x[0]) / columns, dy = (y[1] - y[0]) / rows, s = { x: 0, y: 0 };
  const at = (a, b) => { s.x = a; s.y = b; return f(s); };
  // A little off the grid, so a line exactly on it isn't found twice or missed.
  const ox = x[0] - dx * 0.0137, oy = y[0] - dy * 0.0211;
  let below = new Float64Array(columns + 2), above = new Float64Array(columns + 2);
  for (let i = 0; i <= columns + 1; i++) below[i] = at(ox + i * dx, oy);
  for (let j = 0; j <= rows; j++) {
    for (let i = 0; i <= columns + 1; i++) above[i] = at(ox + i * dx, oy + (j + 1) * dy);
    for (let i = 0; i <= columns; i++) {
      const c = [below[i], below[i + 1], above[i + 1], above[i]];
      const signs = c.map((v) => v > 0);
      if (signs[0] == signs[1] && signs[1] == signs[2] && signs[2] == signs[3]) continue;
      if (!c.every(Number.isFinite)) continue;
      const X = [ox + i * dx, ox + (i + 1) * dx, ox + (i + 1) * dx, ox + i * dx], Y = [oy + j * dy, oy + j * dy, oy + (j + 1) * dy, oy + (j + 1) * dy];
      const hits = [];
      for (let e = 0; e < 4; e++) {
        const g = (e + 1) % 4;
        if (signs[e] == signs[g]) continue;
        let a = 0, b = 1, va = c[e], vb = c[g], m = va / (va - vb), vm = 0;
        for (let k = 0; k < 5; k++) {
          vm = at(X[e] + (X[g] - X[e]) * m, Y[e] + (Y[g] - Y[e]) * m);
          if (vm > 0 == va > 0) { a = m; va = vm; } else { b = m; vb = vm; }
          m = k % 2 ? (a + b) / 2 : a + ((b - a) * va) / (va - vb || 1);
        }
        // At a pole, as in y = tan(x), the sign changes but the value doesn't come near zero.
        if (!(Math.abs(vm) <= Math.max(Math.abs(c[e]), Math.abs(c[g])))) continue;
        hits.push([X[e] + (X[g] - X[e]) * m, Y[e] + (Y[g] - Y[e]) * m]);
      }
      for (let h = 0; h + 1 < hits.length; h += 2) {
        if (test && !test({ x: (hits[h][0] + hits[h + 1][0]) / 2, y: (hits[h][1] + hits[h + 1][1]) / 2 })) continue;
        out.push([...hits[h], ...hits[h + 1]]);
      }
    }
    [below, above] = [above, below];
  }
  return out;
}

/** "Nice" distances between grid lines: 1, 2 or 5 times a power of ten. */
export function tickStep(span, count) {
  const rough = span / Math.max(1, count), power = 10 ** Math.floor(Math.log10(rough)), n = rough / power;
  return (n < 1.5 ? 1 : n < 3.5 ? 2 : n < 7.5 ? 5 : 10) * power;
}
export function ticks([from, to], step) {
  const out = [];
  for (let n = Math.ceil(from / step - 1e-9); n * step <= to + step * 1e-9 && out.length < 200; n++) out.push(n * step || 0);
  return out;
}
export function tickLabel(value, step) {
  if (value == 0) return "0";
  const size = Math.abs(value);
  if (size >= 1e6 || size < 1e-4) return value.toExponential(Math.max(0, Math.min(6, Math.floor(Math.log10(size)) - Math.floor(Math.log10(step))))).replace("e+", "e").replace("-", "−");
  return value.toFixed(Math.max(0, Math.min(10, -Math.floor(Math.log10(step) + 1e-9)))).replace("-", "−");
}

// MARK: shapes in 3D
// Meshes live in a cube from -1 to 1 that stands for the view's ranges. A mesh is {points, normals}: three numbers each
// per corner, three corners per triangle.

const inCube = (range) => { const mid = (range[0] + range[1]) / 2, half = (range[1] - range[0]) / 2; return { to: (v) => (v - mid) / half, from: (c) => mid + c * half, half }; };
const cubes = (view) => [inCube(view.x), inCube(view.y), inCube(view.z)];
const unit = (a) => { const l = Math.hypot(...a) || 1; return [a[0] / l, a[1] / l, a[2] / l]; };
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const minus = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];

/** A grid of points as a mesh, with the lines of the grid. `point(i, j)` is in the cube, or null where there is none. */
function gridMesh(point, columns, rows, every) {
  const P = [], points = [], normals = [], lines = [];
  for (let j = 0; j <= rows; j++) { P.push([]); for (let i = 0; i <= columns; i++) P[j].push(point(i, j)); }
  const far = (a, b) => Math.abs(a[2] - b[2]) > 3 && a[2] * b[2] < 0; // from the top to the bottom at once: a jump
  const N = P.map((row, j) => row.map((p, i) => {
    if (!p) return null;
    const a = row[i + 1] || p, b = row[i - 1] || p, c = P[j + 1]?.[i] || p, d = P[j - 1]?.[i] || p;
    const n = cross(minus(a, b), minus(c, d));
    return Math.hypot(...n) < 1e-12 ? null : unit(n);
  }));
  const triangle = (...corners) => {
    const p = corners.map(([i, j]) => P[j][i]);
    if (p.some((q) => !q) || far(p[0], p[1]) || far(p[1], p[2]) || far(p[0], p[2])) return;
    const flat = cross(minus(p[1], p[0]), minus(p[2], p[0]));
    corners.forEach(([i, j], k) => { points.push(...p[k]); normals.push(...(N[j][i] || unit(flat))); });
  };
  for (let j = 0; j < rows; j++) for (let i = 0; i < columns; i++) { triangle([i, j], [i + 1, j], [i + 1, j + 1]); triangle([i, j], [i + 1, j + 1], [i, j + 1]); }
  const segment = (a, b) => { if (a && b && !far(a, b)) lines.push(...a, ...b); };
  for (let j = 0; j <= rows; j++) for (let i = 0; i <= columns; i++) {
    if (j % every == 0 && i < columns) segment(P[j][i], P[j][i + 1]);
    if (i % every == 0 && j < rows) segment(P[j][i], P[j + 1][i]);
  }
  return { points, normals, lines };
}

/** z = f(x, y) over the view. */
export function surfaceMesh(f, view, test = null, size = 72) {
  const [X, Y, Z] = cubes(view);
  return gridMesh((i, j) => {
    const a = (i / size) * 2 - 1, b = (j / size) * 2 - 1, s = { x: X.from(a), y: Y.from(b) }, z = f(s);
    if (!Number.isFinite(z) || (test && !test({ ...s, z }))) return null;
    return [a, b, Math.max(-50, Math.min(50, Z.to(z)))];
  }, size, size, 6);
}

/** (x(u, v), y(u, v), z(u, v)). */
export function patchMesh(at, u, v, view, test = null, size = 72) {
  const C = cubes(view), u0 = u.from({}), u1 = u.to({}), v0 = v.from({}), v1 = v.to({});
  return gridMesh((i, j) => {
    const p = at({ u: u0 + ((u1 - u0) * i) / size, v: v0 + ((v1 - v0) * j) / size });
    if (!p.every(Number.isFinite) || (test && !test({ x: p[0], y: p[1], z: p[2] }))) return null;
    return p.map((c, k) => Math.max(-50, Math.min(50, C[k].to(c))));
  }, size, size, 6);
}

// Six tetrahedra that fill a cell, by the numbers of its corners (1 = x, 2 = y, 4 = z).
const TETRAHEDRA = [[0, 1, 3, 7], [0, 1, 5, 7], [0, 2, 3, 7], [0, 2, 6, 7], [0, 4, 5, 7], [0, 4, 6, 7]];
/** Where f(x, y, z) = 0. Cuts the cube into cells, and each cell the surface passes through into tetrahedra. */
export function zeroMesh(f, view, test = null, size = 40) {
  const [X, Y, Z] = cubes(view), n = size + 1, values = new Float64Array(n * n * n), s = { x: 0, y: 0, z: 0 };
  const place = (i) => ((i + 0.0137) / (size + 0.03)) * 2 - 1;
  const at = (a, b, c) => { s.x = X.from(a); s.y = Y.from(b); s.z = Z.from(c); return f(s); };
  for (let k = 0, m = 0; k < n; k++) for (let j = 0; j < n; j++) for (let i = 0; i < n; i++) values[m++] = at(place(i), place(j), place(k));
  const points = [], normals = [], h = 1e-3;
  const normal = (p) => unit([at(p[0] + h, p[1], p[2]) - at(p[0] - h, p[1], p[2]), at(p[0], p[1] + h, p[2]) - at(p[0], p[1] - h, p[2]), at(p[0], p[1], p[2] + h) - at(p[0], p[1], p[2] - h)]);
  for (let k = 0; k < size; k++) for (let j = 0; j < size; j++) for (let i = 0; i < size; i++) {
    const corner = (c) => values[i + (c & 1) + n * (j + ((c >> 1) & 1) + n * (k + (c >> 2)))];
    let up = 0, down = 0, bad = false;
    for (let c = 0; c < 8; c++) { const v = corner(c); if (!Number.isFinite(v)) { bad = true; break; } if (v > 0) up++; else down++; }
    if (bad || !up || !down) continue;
    const spot = (c) => [place(i + (c & 1)), place(j + ((c >> 1) & 1)), place(k + (c >> 2))];
    for (const four of TETRAHEDRA) {
      const inside = four.filter((c) => corner(c) > 0), outside = four.filter((c) => !(corner(c) > 0));
      if (!inside.length || !outside.length) continue;
      let pole = false;
      const cut = (a, b) => {
        const va = corner(a), vb = corner(b), t = va / (va - vb), p = spot(a), q = spot(b), m = p.map((v, d) => v + (q[d] - v) * t);
        const vm = at(...m);
        if (!(Math.abs(vm) <= Math.max(Math.abs(va), Math.abs(vb)))) pole = true;
        return m;
      };
      const ring = inside.length == 1 ? outside.map((o) => cut(inside[0], o)) : outside.length == 1 ? inside.map((o) => cut(o, outside[0]))
        : [cut(inside[0], outside[0]), cut(inside[0], outside[1]), cut(inside[1], outside[1]), cut(inside[1], outside[0])];
      if (pole) continue;
      for (const three of ring.length == 3 ? [ring] : [[ring[0], ring[1], ring[2]], [ring[0], ring[2], ring[3]]]) {
        if (test) { const c = [0, 1, 2].map((d) => (three[0][d] + three[1][d] + three[2][d]) / 3); if (!test({ x: X.from(c[0]), y: Y.from(c[1]), z: Z.from(c[2]) })) continue; }
        for (const p of three) { points.push(...p); normals.push(...normal(p)); }
      }
    }
  }
  return { points, normals, lines: [] };
}

/** A curve in space as a thin tube, so it has a width from every side. `lines` are in the graph's own units. */
export function tubeMesh(lines, view, radius = 0.011) {
  const C = cubes(view), points = [], normals = [], sides = 7;
  for (const line of lines) {
    const path = line.map((p) => [C[0].to(p[0]), C[1].to(p[1]), C[2].to(p[2] ?? 0)]).filter((p, i, all) => !i || Math.hypot(...minus(p, all[i - 1])) > 1e-6);
    if (path.length < 2) continue;
    let side = null;
    const rings = path.map((p, i) => {
      const along = unit(minus(path[Math.min(i + 1, path.length - 1)], path[Math.max(i - 1, 0)]));
      // Carried along from ring to ring, so the tube doesn't twist.
      const start = side || (Math.abs(along[2]) < 0.9 ? [0, 0, 1] : [1, 0, 0]);
      const d = start[0] * along[0] + start[1] * along[1] + start[2] * along[2];
      side = unit(start.map((v, k) => v - along[k] * d));
      const other = cross(along, side);
      return Array.from({ length: sides }, (_, n) => {
        const a = (n / sides) * 2 * Math.PI, out = side.map((v, k) => v * Math.cos(a) + other[k] * Math.sin(a));
        return { p: p.map((v, k) => v + out[k] * radius), n: out };
      });
    });
    for (let i = 0; i + 1 < rings.length; i++) for (let n = 0; n < sides; n++) {
      const m = (n + 1) % sides;
      for (const q of [rings[i][n], rings[i + 1][n], rings[i + 1][m], rings[i][n], rings[i + 1][m], rings[i][m]]) { points.push(...q.p); normals.push(...q.n); }
    }
  }
  return { points, normals, lines: [] };
}
export function ballMesh(center, view, radius = 0.035) {
  const C = cubes(view), middle = center.map((v, k) => C[k].to(v)), points = [], normals = [], a = 14, b = 8;
  const spot = (i, j) => { const u = (i / a) * 2 * Math.PI, w = (j / b) * Math.PI; return [Math.cos(u) * Math.sin(w), Math.sin(u) * Math.sin(w), Math.cos(w)]; };
  for (let i = 0; i < a; i++) for (let j = 0; j < b; j++) for (const [x, y] of [[i, j], [i + 1, j], [i + 1, j + 1], [i, j], [i + 1, j + 1], [i, j + 1]]) {
    const n = spot(x, y);
    normals.push(...n); points.push(...n.map((v, k) => middle[k] + v * radius));
  }
  return { points, normals, lines: [] };
}
