// Settings → Editor → "Turn typed math into equations": 3^5 becomes $3^5$ when a space or Return is typed after it.
// Two rules decide. There has to be a number, and there has to be a sign that this is math (^ + * = < > or a function).
// A / or - alone is not such a sign: 12/19, 24/7, I/O, 3-5 pages and 555-1234 stay as they are.
import { StateField, StateEffect } from "@codemirror/state";
import { isolateHistory } from "@codemirror/commands";
import { syntaxTree } from "@codemirror/language";
import { parser } from "./syntax.js";
import { mathProblem } from "./math.js";

const FUNCTIONS = /^(sin|cos|tan|log|ln|exp|sqrt)$/;
const NAMES = { pi: "\\pi", theta: "\\theta" };
const WORDS = new Set("ad ah am an as at be by do eg go ha he hi id ie if in is it la ma me mr ms my no of oh ok on or ox pm re so tv to uh um up us vs we".split(" "));
const LENGTHS = new Set(["cm", "mm", "km", "nm", "ft"]);
/** After a number these are a unit, a time or a place in an order, not letters multiplied together. */
const SUFFIXES = new Set("st nd rd th am pm cm mm km nm ft in yd mi kg mg lb oz ml dl hr ms ns px pt em gb mb kb tb hz db mph kmh D G K".split(" "));
const RELATIONS = [["<=", "\\le "], [">=", "\\ge "], ["!=", "\\neq "], ["=", "="], ["<", "<"], [">", ">"], ["≤", "\\le "], ["≥", "\\ge "], ["≠", "\\neq "], ["≈", "\\approx "]];
const OPERATORS = { "+": "+", "-": "-", "−": "-", "*": "\\cdot ", "·": "\\cdot ", "×": "\\times ", "/": "/", "÷": "\\div ", "±": "\\pm " };

class NotMath extends Error {}
const no = () => { throw new NotMath(); };

/**
 * The LaTeX for `text` if all of it is an expression that should become an equation, or null.
 * `made` lists equations in it that were converted earlier, as {from, to}, so that $2 + 3$ = 5 can become one.
 */
export function toMath(text, made = []) {
  let i = 0, number = false, sign = false, equation = false, depth = 0;
  const lonely = []; // two letters side by side, as in mx + 5; only math in the right company
  const space = () => { const from = i; while (text[i] == " ") i++; return i > from; };
  const letters = () => /^[A-Za-z]+/.exec(text.slice(i))?.[0] || "";

  /** A + or = between two things has a space on both sides or on neither: "3+ years" and "I <3 it" aren't math. */
  function between(find, loose) {
    const from = i, before = space(), found = find();
    if (!found) { i = from; return null; }
    const after = space();
    if (before != after && !(loose && found[0] == "=")) no();
    return found;
  }
  const relation = () => between(() => {
    const hit = RELATIONS.find(([typed]) => text.startsWith(typed, i));
    if (!hit || /^(==|=>|=<|<<|<-|>>|<>)/.test(text.slice(i))) return null;
    i += hit[0].length;
    return [hit[0], hit[1]];
  }, true);
  const operator = () => between(() => {
    const c = text[i];
    if (/^x \d/.test(text.slice(i)) && /\d $/.test(text.slice(0, i))) { i++; return ["/", " \\times "]; } // 2 x 4 = 8; alone it could be a size
    if (!OPERATORS[c] || text[i + 1] == c) return null;
    i++;
    return [c, OPERATORS[c]];
  });

  function expression() {
    if (++depth > 20) no();
    let out = side();
    for (let found; (found = relation());) { sign = equation = true; out += spaced(found[1]) + side(); }
    depth--;
    return out;
  }
  const spaced = (op) => (op.endsWith(" ") ? ` ${op}` : ` ${op} `);
  function side() {
    const pairs = lonely.length;
    let out = product(), operators = 0;
    for (let found; (found = operator());) {
      operators++;
      if (!"-−/".includes(found[0])) sign = true;
      out += (found[1] == "/" ? "/" : spaced(found[1])) + product();
    }
    if (operators) for (let n = pairs; n < lonely.length; n++) lonely[n] = true;
    return out;
  }

  /** Things written right next to each other: 4ac, 2(x+1), 3x^2y. */
  function product() {
    let out = "";
    if (/^[-−](?=\S)/.test(text.slice(i))) { out = "-"; i++; }
    const first = i;
    let last = "";
    while (i < text.length) {
      const c = text[i], earlier = made.find((m) => m.from == i);
      if (earlier) {
        if (last) no();
        out += text.slice(earlier.from + 1, earlier.to - 1);
        i = earlier.to;
        number = sign = true;
        if (i < text.length && !/[ )]/.test(text[i]) && !OPERATORS[text[i]] && !/[=<>!≤≥≠≈]/.test(text[i])) no();
        return out;
      }
      if (/[\d.]/.test(c)) {
        if (last) no(); // B12, x2, (3)4
        out += amount();
        last = "number";
      } else if (c == "(") {
        out += `(${group()})`;
        last = "group";
      } else if (/[A-Za-zα-ωΓΔΘΛΞΠΣΦΨΩ]/.test(c)) {
        const name = letters();
        if (FUNCTIONS.test(name)) { out += call(name); last = "group"; continue; }
        if (NAMES[name]) { i += name.length; out += NAMES[name] + " "; last = "letter"; } else if (!name || name.length == 1) {
          if (name && last == "number" && SUFFIXES.has(name)) no(); // 3D, 4K
          i++;
          out += c;
          last = "letter";
          const primes = /^'+(?=\()/.exec(text.slice(i))?.[0] || "";
          i += primes.length;
          out += primes;
        } else if (name.length == 2) {
          i += 2;
          if (last == "number" && SUFFIXES.has(name.toLowerCase())) no(); // 3pm, 5th, 10px
          if (last != "number" && text[i] == "^" && LENGTHS.has(name)) out += `\\text{${name}}`;
          else {
            if (WORDS.has(name.toLowerCase())) no();
            if (last != "number" && text[i] != "^") lonely.push(false);
            out += name;
          }
          last = "letter";
        } else no();
        if (text[i] == "_") out += below();
      } else break;
      out += above();
    }
    if (i == first) no();
    return out;
  }

  function amount() {
    const found = /^(\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?|\.\d+)/.exec(text.slice(i))?.[0] || no();
    i += found.length;
    if (/^[.,]?\d|^[.,:]\S/.test(text.slice(i))) no(); // 3.5.1, 10:30
    number = true;
    let out = found.replace(/,/g, "{,}");
    if (text[i] == "%") { i++; out += "\\%"; } else if (/^!( |[-+*/)]|$)/.test(text.slice(i)) && i + 1 < text.length) { i++; out += "!"; }
    return out;
  }
  function group(close = ")") {
    i++;
    const out = expression();
    if (text[i] != close) no();
    i++;
    return out;
  }
  function call(name) {
    i += name.length;
    let out = `\\${name}`;
    if (name != "sqrt") { if (text[i] == "_") out += below(); out += above(); }
    if (text[i] != "(") no();
    sign = true;
    const inside = group();
    return name == "sqrt" ? `\\sqrt{${inside}}` : `${out}(${inside})`;
  }

  function below() {
    i++;
    const found = /^(\d+|[A-Za-z])(?![\w])/.exec(text.slice(i))?.[1];
    if (!found) { if (text[i] != "{") no(); return `_{${group("}")}}`; }
    i += found.length;
    if (/\d/.test(found)) number = sign = true;
    return found.length > 1 ? `_{${found}}` : `_${found}`;
  }
  /** What follows ^. LaTeX raises only one character unless the rest is in braces: 10^12 has to become 10^{12}. */
  function above() {
    const spacedOut = /^ *\^ */.exec(text.slice(i))?.[0];
    if (!spacedOut) return "";
    if (spacedOut[0] == " " != spacedOut.endsWith(" ")) no();
    i += spacedOut.length;
    let out = "";
    if (/[-−]/.test(text[i] || "")) { out = "-"; i++; }
    if (/[\d.]/.test(text[i] || "")) out += amount();
    else if (text[i] == "(") out += group();
    else if (text[i] == "{") out += group("}");
    else {
      const name = letters();
      if (NAMES[name]) { out += NAMES[name]; i += name.length; } else if (name.length == 1 || (name.length > 1 && name.length < 3 && !SUFFIXES.has(name) && !WORDS.has(name.toLowerCase()))) { out += name[0]; i++; } else no();
    }
    sign = true;
    out += above();
    return out.length == 1 ? `^${out}` : `^{${out}}`;
  }

  try {
    const out = expression();
    if (i != text.length || !number || !sign) return null;
    if (lonely.length && (!equation || lonely.includes(false))) return null;
    if (/^I( |<|>|\+)/.test(text) && !/^I *=/.test(text)) return null; // I + 2 friends, I<3
    const latex = out.replace(/ +/g, " ").replace(/ (?=[)}^_]|$)/g, "").trim();
    return mathProblem(latex, false) ? null : latex;
  } catch (e) {
    if (e instanceof NotMath) return null;
    throw e;
  }
}

/** What may stand right before an expression: a space, an opening bracket or quote, or the start of bold, italics… */
const START = /(?:^|\s)[("'“‘]*(?:\*{1,3}|__|==|~~)?$/;
/** Right after one of these, what follows is the rest of something that wasn't math as a whole: 10:30 + 5 * 2. */
const REST = /\S\s*(?:[+*\/×÷^<>]|==|=>|->|\d\S*\s+[-−x])\s+$/;
const AFTER = /[.,;:!?)"'”’*_=~]/;

/** The expression that ends `before` (a line up to the cursor), as {from, to, latex}, or null. */
export function findMath(before, made = []) {
  for (let to = before.length; to > 0; to--) {
    for (let from = Math.max(0, to - 300); from < to; from++) {
      const ahead = before.slice(Math.max(0, from - 40), from);
      if (/\s/.test(before[from]) || !START.test(ahead) || (from > 40 && !ahead.trim()) || REST.test(ahead) || made.some((m) => from > m.from && from < m.to)) continue;
      const inside = made.filter((m) => m.from >= from && m.to <= to).map((m) => ({ from: m.from - from, to: m.to - from }));
      if (inside.length == 1 && inside[0].from == 0 && inside[0].to == to - from) return null; // nothing new
      const latex = toMath(before.slice(from, to), inside);
      if (latex != null) return { from, to, latex };
    }
    if (!AFTER.test(before[to - 1])) return null;
  }
  return null;
}

const converted = StateEffect.define();
/** Equations made here (they can still grow), and places where one was undone (left alone from then on). */
export const autoMath = StateField.define({
  create: () => ({ made: [], left: [] }),
  update(value, tr) {
    if (!tr.docChanged && !tr.effects.some((e) => e.is(converted))) return value;
    let { made, left } = value;
    if (tr.docChanged) {
      left = left.map((p) => ({ from: tr.changes.mapPos(p.from, 1), to: tr.changes.mapPos(p.to, -1) })).filter((p) => p.from < p.to);
      const kept = [];
      for (const m of made) {
        // Undo swaps the whole equation for what was typed; mapping outwards finds it.
        const from = tr.changes.mapPos(m.from, -1), to = tr.changes.mapPos(m.to, 1), text = tr.state.sliceDoc(from, to);
        if (/^\$[^$\n]+\$$/.test(text)) kept.push({ from, to });
        else if (tr.isUserEvent("undo") && from < to) left = [...left, { from, to }];
      }
      made = kept;
    }
    for (const e of tr.effects) if (e.is(converted)) made = [...made.filter((m) => m.to <= e.value.from || m.from >= e.value.to), e.value];
    return { made, left };
  },
});

const NOT_HERE = /^(FencedCode|CodeBlock|InlineCode|BlockMath|InlineMath|NoteLink|Link|Image|URL|Autolink|HTMLTag|HTMLBlock|Comment)$/;
const countMath = (text) => { let found = []; parser.parse(text).iterate({ enter(n) { if (n.name == "InlineMath") found.push([n.from, n.to]); } }); return found; };

/** The change that turns what ends at `end` into an equation, or null. */
export function mathBefore(state, end) {
  const line = state.doc.lineAt(end), before = line.text.slice(0, end - line.from);
  if (!/\d/.test(before) || /\s$/.test(before) || before.length > 2000) return null;
  const { made, left } = state.field(autoMath);
  const here = made.filter((m) => m.from >= line.from && m.to <= end).map((m) => ({ from: m.from - line.from, to: m.to - line.from }));
  const found = findMath(before, here);
  if (!found) return null;
  const from = line.from + found.from, to = line.from + found.to;
  if (left.some((p) => p.from < to && p.to > from) || before[found.from - 1] == "\\") return null;

  let blocked = false;
  syntaxTree(state).iterate({ from, to, enter(n) {
    if (NOT_HERE.test(n.name) && n.from < to && n.to > from && !made.some((m) => m.from == n.from && m.to == n.to)) blocked = true;
  } });
  if (blocked) return null;

  // Read the new line the way Memo will: this has to be an equation, and everything else has to stay what it was.
  const insert = `$${found.latex}$`, after = line.text.slice(0, found.from) + insert + line.text.slice(found.to);
  const maths = countMath(after), inside = here.filter((m) => m.from >= found.from && m.to <= found.to).length;
  if (!maths.some(([a, b]) => a == found.from && b == found.from + insert.length) || maths.length != countMath(line.text).length - inside + 1) return null;
  return {
    changes: { from, to, insert }, effects: converted.of({ from, to: from + insert.length }),
    annotations: isolateHistory.of("full"), userEvent: "input.math",
  };
}
