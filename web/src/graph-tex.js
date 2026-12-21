// Graph lines are kept in the note as plain text, like "y = (x + 1)/2". While they are shown or typed they are math:
// toTex turns a line into LaTeX to show it, and fromTex turns what was typed back into text for the note.

const GREEK = {
  alpha: "α", beta: "β", gamma: "γ", delta: "δ", epsilon: "ε", varepsilon: "ε", zeta: "ζ", eta: "η", theta: "θ", vartheta: "ϑ",
  iota: "ι", kappa: "κ", lambda: "λ", mu: "μ", nu: "ν", xi: "ξ", pi: "π", varpi: "ϖ", rho: "ρ", varrho: "ϱ", sigma: "σ",
  varsigma: "ς", tau: "τ", upsilon: "υ", phi: "φ", varphi: "φ", chi: "χ", psi: "ψ", omega: "ω",
  Gamma: "Γ", Delta: "Δ", Theta: "Θ", Lambda: "Λ", Xi: "Ξ", Pi: "Π", Sigma: "Σ", Upsilon: "Υ", Phi: "Φ", Psi: "Ψ", Omega: "Ω",
};
const LETTER_TEX = Object.fromEntries(Object.entries(GREEK).filter(([n]) => !n.startsWith("var")).map(([n, c]) => [c, "\\" + n]));
Object.assign(LETTER_TEX, { "ε": "\\varepsilon", "φ": "\\varphi", "ϑ": "\\vartheta", "ϖ": "\\varpi", "ϱ": "\\varrho", "ς": "\\varsigma" });

/** Functions a graph knows, and how each is shown. */
const SHOWN = {
  sin: "\\sin", cos: "\\cos", tan: "\\tan", sec: "\\sec", csc: "\\csc", cot: "\\cot", sinh: "\\sinh", cosh: "\\cosh", tanh: "\\tanh",
  asin: "\\arcsin", acos: "\\arccos", atan: "\\arctan", arcsin: "\\arcsin", arccos: "\\arccos", arctan: "\\arctan",
  exp: "\\exp", ln: "\\ln", log: "\\log", min: "\\min", max: "\\max",
  sign: "\\operatorname{sign}", round: "\\operatorname{round}", mod: "\\operatorname{mod}",
};
/** These are drawn around what they take. */
const WRAPS = { sqrt: 1, cbrt: 1, abs: 1, floor: 1, ceil: 1 };
const FUNCTION_NAMES = [...Object.keys(SHOWN), ...Object.keys(WRAPS)];
const CONSTANTS = ["pi", "tau", "theta"];

// MARK: text → LaTeX

function tokens(text, names) {
  const known = [...FUNCTION_NAMES, ...CONSTANTS, ...names].sort((a, b) => b.length - a.length);
  const out = [];
  let i = 0;
  while (i < text.length) {
    const rest = text.slice(i), c = text[i];
    let m;
    if (/\s/.test(c)) { i++; continue; }
    if ((m = /^(\d+\.?\d*|\.\d+)(e[+-]?\d+(?![\w.]))?/i.exec(rest))) { out.push({ type: "number", value: m[0] }); i += m[0].length; continue; }
    if ((m = /^[\p{L}]/u.exec(rest))) {
      const name = known.find((k) => rest.startsWith(k)) || m[0];
      i += name.length;
      const sub = /^_(?:\{(\w+)\}|(\w+))/.exec(text.slice(i));
      if (sub) i += sub[0].length;
      const primes = /^['′]+/.exec(text.slice(i))?.[0] || "";
      i += primes.length;
      out.push({ type: "name", value: name, sub: sub ? sub[1] || sub[2] : null, primes: primes.length });
      continue;
    }
    if ((m = /^(<=|>=|\*\*|[-+*/^()|,=<>!{}[\]≤≥×·÷−])/.exec(rest))) {
      out.push({ type: "op", value: { "≤": "<=", "≥": ">=", "×": "*", "·": "*", "÷": "/", "−": "-", "**": "^" }[m[0]] || m[0] });
      i += m[0].length;
      continue;
    }
    out.push({ type: "other", value: c });
    i++;
  }
  return out;
}

const escapeTex = (s) => s.replace(/[\\{}$&#%_^~]/g, (c) => (c == "\\" ? "\\backslash " : c == "~" ? "\\sim " : c == "^" ? "\\hat{}" : "\\" + c));
function nameTex(token) {
  const { value, sub, primes } = token;
  let tex = value == "theta" || value == "pi" || value == "tau" ? "\\" + value : LETTER_TEX[value] || ([...value].length > 1 ? `\\mathrm{${value}}` : value);
  if (sub) tex += `_{${[...sub].map((c) => LETTER_TEX[c] || c).join("")}}`;
  return tex + "'".repeat(primes);
}
const OP_TEX = { "*": "\\cdot ", "<=": "\\le ", ">=": "\\ge ", "{": "\\lbrace ", "}": "\\rbrace ", "[": "\\lbrack ", "]": "\\rbrack ", "|": "|" };
const bare = (node) => (node.group ? node.inner : node.tex);

/** A graph line as LaTeX. What can't be read (a line still being written) is shown as it is. */
export function toTex(text, names = []) {
  const list = tokens(text, names);
  try { return readTex(list); } catch { return list.map((t) => (t.type == "name" ? nameTex(t) : t.type == "number" ? t.value : t.type == "op" ? OP_TEX[t.value] || t.value : escapeTex(t.value))).join(""); }
}

function readTex(list) {
  let i = 0, bars = 0;
  const peek = (value) => list[i]?.type == "op" && list[i].value == value;
  const take = (value) => (peek(value) ? (i++, true) : false);
  const need = (value) => { if (!take(value)) throw new Error(value); };
  const startsValue = () => { const t = list[i]; return t && (t.type == "name" || t.type == "number" || (t.type == "op" && (t.value == "(" || (t.value == "|" && !bars)))); };

  const sum = () => {
    let tex = product().tex;
    for (;;) {
      if (take("+")) tex += "+" + product().tex;
      else if (take("-")) tex += "-" + product().tex;
      else return { tex };
    }
  };
  const product = () => {
    let left = unary();
    for (;;) {
      if (take("*")) left = { tex: left.tex + "\\cdot " + unary().tex };
      else if (take("/")) left = { tex: `\\frac{${bare(left)}}{${bare(unary())}}` };
      else if (startsValue()) { const right = power().tex; left = { tex: left.tex + (/\d$/.test(left.tex) && /^[\d.]/.test(right) ? "\\cdot " : "") + right }; }
      else return left;
    }
  };
  const unary = () => (take("-") ? { tex: "-" + unary().tex } : take("+") ? unary() : power());
  const power = () => {
    let base = value();
    if (take("^")) base = { tex: `${base.tex}^{${bare(unary())}}` };
    return base;
  };
  const list_ = (close) => {
    const outer = bars;
    bars = 0;
    const items = [sum().tex];
    while (take(",")) items.push(sum().tex);
    need(close);
    bars = outer;
    return items.join(",");
  };
  const value = () => {
    let out = atom();
    while (take("!")) out = { tex: out.tex + "!" };
    return out;
  };
  const paren = (inner) => ({ tex: `\\left(${inner}\\right)`, group: true, inner });
  const atom = () => {
    const token = list[i++];
    if (!token) throw new Error("end");
    if (token.type == "number") { const [digits, power] = token.value.toLowerCase().split("e"); return { tex: power ? `${digits}\\cdot 10^{${Number(power)}}` : digits }; }
    if (token.type == "op" && token.value == "(") return paren(list_(")"));
    if (token.type == "op" && token.value == "|") {
      bars++;
      const inside = sum().tex;
      bars--;
      need("|");
      return { tex: `\\left|${inside}\\right|` };
    }
    if (token.type != "name") throw new Error("odd");
    const name = token.value;
    if (!(name in SHOWN) && !(name in WRAPS)) return { tex: nameTex(token) };
    let raised = null;
    if (take("^")) raised = take("-") ? "-" + atom().tex : bare(atom());
    let arg, group = false;
    if (peek("(")) { i++; arg = list_(")"); group = true; }
    else {
      if (!startsValue()) throw new Error("argument");
      let tex = power().tex;
      while (list[i] && list[i].type != "op") tex += power().tex;
      arg = tex;
    }
    const sub = token.sub ? `_{${token.sub}}` : "";
    if (name in WRAPS) {
      const tex = name == "sqrt" ? `\\sqrt{${arg}}` : name == "cbrt" ? `\\sqrt[3]{${arg}}` : name == "abs" ? `\\left|${arg}\\right|` : name == "floor" ? `\\left\\lfloor ${arg}\\right\\rfloor ` : `\\left\\lceil ${arg}\\right\\rceil `;
      return { tex: raised ? `\\left(${tex}\\right)^{${raised}}` : tex };
    }
    return { tex: SHOWN[name] + sub + (raised ? `^{${raised}}` : "") + (group ? `\\left(${arg}\\right)` : " " + arg) };
  };

  // y = …, a < x <= b; then {conditions} and a slider's [from, to].
  let tex = sum().tex;
  while (list[i]?.type == "op" && ["=", "<", ">", "<=", ">="].includes(list[i].value)) tex += OP_TEX[list[i++].value] || list[i - 1].value, tex += sum().tex;
  while (take("{")) {
    const parts = [];
    for (;;) {
      let part = sum().tex;
      while (list[i]?.type == "op" && ["=", "<", ">", "<=", ">="].includes(list[i].value)) part += (OP_TEX[list[i++].value] || list[i - 1].value) + sum().tex;
      parts.push(part);
      if (!take(",")) break;
    }
    need("}");
    tex += `\\left\\lbrace ${parts.join(",")}\\right\\rbrace `;
  }
  if (take("[")) { const parts = [sum().tex]; while (take(",")) parts.push(sum().tex); need("]"); tex += `\\left\\lbrack ${parts.join(",")}\\right\\rbrack `; }
  if (i < list.length) throw new Error("left over");
  return tex;
}

// MARK: LaTeX → text

/** LaTeX, as a math field writes it, read into pieces: {cmd}, {char}, or {group: [...]} for { }. */
function readLatex(latex) {
  let i = 0;
  const group = (end) => {
    const out = [];
    while (i < latex.length) {
      const c = latex[i];
      if (c == "}") { i++; if (end) return out; continue; }
      if (c == "{") { i++; out.push({ group: group(true) }); continue; }
      if (c == "\\") {
        const m = /^\\([a-zA-Z]+\*?|.)/.exec(latex.slice(i));
        i += m[0].length;
        out.push({ cmd: m[1] });
        continue;
      }
      if (c == "%") { while (i < latex.length && latex[i] != "\n") i++; continue; }
      i++;
      if (!/\s/.test(c)) out.push({ char: c });
    }
    return out;
  };
  return group(false);
}

const RELATION = { "=": "=", "<": "<", ">": ">", le: "<=", leq: "<=", leqslant: "<=", ge: ">=", geq: ">=", geqslant: ">=", lt: "<", gt: ">", ne: "≠", neq: "≠" };
const TIMES = new Set(["cdot", "times", "ast", "cdotp"]);
const IGNORED = new Set([",", ";", ":", "!", " ", "quad", "qquad", "displaystyle", "textstyle", "left", "right", "big", "Big", "bigl", "bigr", "Bigl", "Bigr", "middle", "limits", "nolimits", "mathstrut", "strut"]);
const STYLE = new Set(["mathrm", "mathit", "mathbf", "mathsf", "mathtt", "operatorname", "text", "textrm", "mathnormal", "boldsymbol", "bm", "mathbb", "mathcal", "textit", "textbf"]);
const OPENS = { "(": "(", "[": "[", "\\{": "{", lbrace: "{", lbrack: "[", "|": "|", vert: "|", lvert: "|", "\\|": "|", langle: "(", lfloor: "floor(", lceil: "ceil(" };
const CLOSES = { ")": ")", "]": "]", "\\}": "}", rbrace: "}", rbrack: "]", "|": "|", vert: "|", rvert: "|", "\\|": "|", rangle: ")", rfloor: ")", rceil: ")", ".": "" };
const fenceOf = (piece, table) => (piece?.char ? table[piece.char] : piece?.cmd != null ? table[piece.cmd.length == 1 ? "\\" + piece.cmd : piece.cmd] : undefined);

/**
 * What was typed in a math field, as the text a graph line keeps. The text is spaced to be read: "y = (x + 1)/2".
 */
export function fromTex(latex) {
  return join(words(readLatex(latex)));
}

/** The pieces as text, in parts that `join` puts together. */
function words(pieces) {
  const out = []; // parts: {text, kind}: kind is "value" (something that can be multiplied), "op", "rel", "open", "fn"
  const push = (text, kind) => {
    if (!text) return;
    const last = out[out.length - 1];
    if (last && last.kind == "value" && (kind == "value" || kind == "fn")) {
      const a = last.text.slice(-1), b = text[0];
      // 2x, x(…) and (…)x are fine. Two names, or a number after something, need a space: "a x", "x^2 3".
      if (/[\p{L}\d_'′.)\]|!}]/u.test(a) && /[\p{L}\d.]/u.test(b) && !(/\d/.test(a) && /\p{L}/u.test(b) && last.number)) last.text += " ";
      else if (a == "|" && b == "|") last.text += " ";
    }
    if (last && last.kind == "fn" && /[\p{L}\d.|]/u.test(text[0])) last.text += " ";
    out.push({ text, kind });
  };
  const operand = (pieces_) => join(words(pieces_));
  /** The group after a command: {…}, or one piece. */
  let i = 0;
  const arg = () => {
    const piece = pieces[i++];
    if (!piece) return [];
    return piece.group || [piece];
  };
  const wrap = (text, denominator) => (simple(text, denominator) ? text : `(${text})`);
  const operandLast = () => out[out.length - 1];

  while (i < pieces.length) {
    const piece = pieces[i++];
    if (piece.group) { const inner = operand(piece.group); if (inner) push(inner, "value"); continue; }
    if (piece.char != null) {
      const c = piece.char;
      if (/[\d.]/.test(c)) {
        const last = operandLast();
        if (last && last.kind == "value" && /^[\d.]+$/.test(last.text) && last.number) { last.text += c; continue; }
        push(c, "value");
        out[out.length - 1].number = true;
        continue;
      }
      if (/\p{L}/u.test(c)) { push(c, "value"); continue; }
      if (c == "^") {
        const group = arg(), last = operandLast();
        if (group.length && group.every((p) => p.cmd == "prime" || p.cmd == "doubleprime" || p.char == "'")) { if (last) last.text += group.map((p) => (p.cmd == "doubleprime" ? "''" : "'")).join(""); continue; }
        const raised = operand(group);
        if (raised == "′" || raised == "'" || /^['′]+$/.test(raised)) { if (last) last.text += raised.replace(/′/g, "'"); continue; }
        const text = `^${raised.length == 1 || /^-?\d+$/.test(raised) || balanced(raised) ? raised : `(${raised})`}`;
        if (last) last.text += text; else push(text, "value");
        if (last) last.number = false;
        continue;
      }
      if (c == "_") {
        const sub = operand(arg()).replace(/\s/g, ""), last = operandLast();
        const text = /^\w$/.test(sub) ? `_${sub}` : `_{${sub}}`;
        if (last) { last.text += text; last.number = false; } else push(text, "value");
        continue;
      }
      if (c == "'") { const last = operandLast(); if (last) last.text += "'"; continue; }
      if (c in RELATION) { push(` ${RELATION[c]} `, "rel"); continue; }
      if (c == "+" || c == "-") {
        const last = operandLast();
        const binary = last && (last.kind == "value");
        push(binary ? ` ${c} ` : c, "op");
        continue;
      }
      if (c == "*") { push(" * ", "op"); continue; }
      if (c == "/") { push("/", "op"); continue; }
      if (c == "!") { const last = operandLast(); if (last) last.text += "!"; continue; }
      if (c == ",") { push(", ", "op"); continue; }
      if (c == "(" || c == "[" || c == "|") { push(c, c == "|" ? "op" : "open"); continue; }
      if (c == ")" || c == "]") { const last = operandLast(); if (last) { last.text += c; last.kind = "value"; } else push(c, "value"); continue; }
      push(c, "value");
      continue;
    }
    const cmd = piece.cmd;
    if (cmd == "frac" || cmd == "dfrac" || cmd == "tfrac" || cmd == "cfrac") {
      const top = operand(arg()), bottom = operand(arg());
      const last = operandLast(), text = `${wrap(top)}/${wrap(bottom, true)}`;
      // After something it would multiply, "2 1/x" would read as "21/x": keep the fraction whole.
      push(last && last.kind == "value" ? `(${top})/${wrap(bottom, true)}` : text, "value");
      continue;
    }
    if (cmd == "sqrt") {
      let root = null;
      if (pieces[i]?.char == "[") { const start = i + 1; let end = start; while (end < pieces.length && pieces[end].char != "]") end++; root = operand(pieces.slice(start, end)); i = end + 1; }
      const inner = operand(arg());
      push(!root || root == "2" ? `sqrt(${inner})` : root == "3" ? `cbrt(${inner})` : `(${inner})^(1/${wrap(root, true)})`, "value");
      continue;
    }
    if (cmd == "left" || cmd == "bigl" || cmd == "Bigl" || cmd == "biggl") {
      // \left( … \right): read up to the matching \right.
      const open = pieces[i++];
      let depth = 1, end = i;
      for (; end < pieces.length; end++) {
        const p = pieces[end];
        if (p.cmd == "left") depth++;
        if (p.cmd == "right" && --depth == 0) break;
      }
      const inner = operand(pieces.slice(i, end)), close = pieces[end + 1];
      i = end + 2;
      const o = fenceOf(open, OPENS) ?? "(", c = close ? fenceOf(close, CLOSES) ?? ")" : "";
      push(o + inner + c, "value");
      continue;
    }
    if (cmd == "right") { i++; continue; }
    if (cmd in RELATION) { push(` ${RELATION[cmd]} `, "rel"); continue; }
    if (TIMES.has(cmd)) { push(" * ", "op"); continue; }
    if (cmd == "div") { push("/", "op"); continue; }
    if (cmd == "pm" || cmd == "mp") { push(" + ", "op"); continue; }
    if (cmd in GREEK) { push(GREEK[cmd], "value"); continue; }
    if (cmd == "exponentialE") { push("e", "value"); continue; }
    if (cmd == "imaginaryI") { push("i", "value"); continue; }
    if (cmd == "prime" || cmd == "doubleprime") { const last = operandLast(); if (last) last.text += cmd == "prime" ? "'" : "''"; continue; }
    if (cmd == "placeholder") { arg(); continue; }
    if (cmd == "lbrace" || cmd == "{") { push("{", "open"); continue; }
    if (cmd == "rbrace" || cmd == "}") { const last = operandLast(); if (last) { last.text += "}"; last.kind = "value"; } continue; }
    if (cmd == "lbrack") { push("[", "open"); continue; }
    if (cmd == "rbrack") { const last = operandLast(); if (last) { last.text += "]"; last.kind = "value"; } continue; }
    if (cmd == "vert" || cmd == "lvert" || cmd == "rvert" || cmd == "mid") { push("|", "value"); continue; }
    if (cmd == "lfloor" || cmd == "lceil") { push(cmd == "lfloor" ? "floor(" : "ceil(", "open"); continue; }
    if (cmd == "rfloor" || cmd == "rceil") { const last = operandLast(); if (last) { last.text += ")"; last.kind = "value"; } continue; }
    if (STYLE.has(cmd)) {
      const inner = operand(arg()).replace(/\s/g, "");
      const name = inner.replace(/^arc/, "arc");
      push(name, FUNCTION_NAMES.includes(name) || name == "arcsec" ? "fn" : "value");
      continue;
    }
    if (IGNORED.has(cmd)) continue;
    if (cmd == "infty") { push("∞", "value"); continue; }
    if (cmd == "backslash") { push("\\", "value"); continue; }
    if (cmd == "sim") { push("~", "value"); continue; }
    if (cmd == "hat") { arg(); push("^", "op"); continue; }
    if (cmd.length == 1) { push(cmd, "value"); continue; } // \# \$ \_ …
    // \sin, \log, \max …: a function, written by name.
    push(cmd, FUNCTION_NAMES.includes(cmd) ? "fn" : "value");
  }
  return out;
}

/** Whether the text is one thing in brackets: "(x + 1)", "sin(x)", "|x|". */
function balanced(text) {
  const m = /^[\p{L}_\d{}]*\(/u.exec(text) || /^\|/.exec(text);
  if (!m) return false;
  const open = text[m[0].length - 1], close = open == "(" ? ")" : "|";
  if (open == "|") return /^\|[^|]*\|$/.test(text);
  let depth = 0;
  for (let n = m[0].length - 1; n < text.length; n++) {
    if (text[n] == "(") depth++;
    else if (text[n] == ")" && --depth == 0) return n == text.length - 1;
  }
  return false;
}
/** Whether text needs no brackets before / (top) or after it (bottom). */
function simple(text, bottom) {
  if (/^-?(\d+\.?\d*|\.\d+)$/.test(text) || /^[\p{L}](_\{?\w+\}?)?'*$/u.test(text) || balanced(text)) return true;
  if (bottom) return /^([\p{L}]|\d+\.?\d*)(_\{?\w+\}?)?\^(-?\d+|[\p{L}]|\(.*\))$/u.test(text) && (!text.includes("(") || balanced(text.slice(text.indexOf("^") + 1)));
  // On top, anything that is a product reads the same: 2x/3 is (2x)/3. A sum, a comparison or a list does not.
  let depth = 0;
  for (let n = 0; n < text.length; n++) {
    const c = text[n];
    if (c == "(" || c == "[" || c == "{") depth++;
    else if (c == ")" || c == "]" || c == "}") depth--;
    else if (!depth && (/[=<>,≠]/.test(c) || ((c == "+" || c == "-") && n > 0 && text[n - 1] == " "))) return false;
  }
  return true;
}

/** Parts back to text. A function's name and what it takes join with no space before ( and one otherwise. */
function join(parts) {
  let text = "";
  parts.forEach((p, n) => {
    if (p.kind == "fn" && parts[n + 1] && /^[(^_]/.test(parts[n + 1].text)) { text += p.text.trimEnd(); return; }
    text += p.text;
  });
  return text.replace(/\s+/g, " ").replace(/\( /g, "(").replace(/ \)/g, ")").trim();
}
