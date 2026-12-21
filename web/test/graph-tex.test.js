// Graph lines are typed as math and kept as text: text → LaTeX → text must mean the same thing.
import test from "node:test";
import assert from "node:assert/strict";
import { readGraph, splitGraph } from "../src/graph-math.js";
import { toTex, fromTex } from "../src/graph-tex.js";

const POINTS = [{ x: 2, y: 3, z: 0.5, t: 0.7, theta: 1.1, u: 0.3, v: 0.9 }, { x: -1.3, y: 0.4, z: -2, t: 2.1, theta: 2.5, u: 1.2, v: 0.2 }];
/** What a graph makes of its last line: its kind, error, and values at a few points. */
function meaning(source) {
  const { lines } = splitGraph(source), graph = readGraph(lines), item = graph.items.at(-1);
  const at = (f) => POINTS.map((p) => { try { const v = f(p); return Array.isArray(v) ? v.map((n) => +n.toPrecision(10)) : typeof v == "number" ? +v.toPrecision(10) : v; } catch { return "throws"; } });
  return { kind: item.kind, draws: item.draws, error: item.error, name: item.name, values: item.run ? at(item.run) : null, implicit: item.implicit ? at(item.implicit) : null, test: item.test ? at(item.test) : null, at: item.at ? at(item.at) : null, slider: item.slider, value: graph.values[item.name] };
}
const LINES = [
  "y = x^2", "y = x^2 + 1", "y = a sin(x)", "y = (x+1)/(x-1)", "y = sqrt(x^2+1)", "r = 1 + cos(θ)", "y > x", "x^2 + y^2 = 9", "(2, 3)", "f(x) = e^(-x^2/2)",
  "y = |x|", "y = log_2(x)", "y = log_{10}(x)", "y = x {0 < x < 5}", "y = 3x!", "z = x^2 - y^2", "(cos t, sin t, t/5)", "y = pi/2 * x", "y = sin^-1(x/4)", "y = x^(1/3)", "y = 2^x/3",
  "y <= 2x+1", "y = ln x", "y = sin 2x", "y = 1/2 x", "y = 3/2x", "y = 1/(2x)", "y = 2^3^x", "y = -x^2", "y = (-x)^2", "y = 2(x+1)", "y = (x+1)(x-1)", "y = x|y|",
  "1 + 2*3", "2^-1", "6/2*3", "1 - 2 - 3", "2 - -3", "5!", ".5 + 1e2", "7 − 2 × 3 ÷ 6", "2**3", "xe^x", "sin^2(x)", "sin(x)^2", "arctan(x)", "ln(e^x)", "log(1000)",
  "log(8, 2)", "sqrt x", "||x| - 5|", "abs(-x)", "max(x, y, 1)", "mod(-1, 3)", "floor(2.7x)", "ceil(x)", "(-8)^(1/3)", "cbrt(-8x)", "0.5!", "x^2 - 1", "xy = 1", "y = sin(xy)",
  "0 < x < 5", "x^2 + y^2 <= 4", "r = theta", "(cos(t), sin(t))", "sin(x)cos(y)", "x^2 + y^2 + z^2 = 9", "(cos(u)sin(v), sin(u)sin(v), cos(v))", "y = x/2/3", "y = x/(2/3)",
  "y = 2/x^2", "y = 1/sin(x)", "y = (x^2 + 1)/(2x)", "y = e^x/x", "y = x^-1", "y = 10^(x/2)", "y = 4x/2", "y = -x/2", "y = x - 1/2", "y = 2 1/2", "y = τ x", "y = x^2x",
  "y = 3sin(x)/2", "y = sin(x)/x", "y = x {x > 0, y < 2}", "y = 1 - e^(-x)", "y = x^0.5", "y = 2.5x", "y = cos(x)^2 + sin(x)^2", "y = sec x + csc x", "y = sign(x)round(x)",
];
const WITH_NAMES = [["a = 2\nb_1 = 3", "y = a b_1 x"], ["k = 2", "y = k x^k"], ["f(x) = x^2", "y = f(x + 1)"], ["f(x) = x^2", "y = f'(x)"], ["a = 3", "a = 1 [0, 3]"], ["c = 2", "y = c/2 x"]];

test("text → LaTeX → text means the same", () => {
  for (const line of LINES) {
    const tex = toTex(line), back = fromTex(tex);
    assert.deepEqual(meaning(back), meaning(line), `${line} → ${tex} → ${back}`);
  }
  for (const [before, line] of WITH_NAMES) {
    const back = fromTex(toTex(line));
    assert.deepEqual(meaning(before.split("\n").filter((l) => !l.startsWith(line.split("=")[0])).join("\n") + "\n" + back), meaning(before.split("\n").filter((l) => !l.startsWith(line.split("=")[0])).join("\n") + "\n" + line), `${line} → ${back}`);
  }
});

test("fractions, powers and roots are shown as math", () => {
  assert.equal(toTex("y = (x+1)/2"), "y=\\frac{x+1}{2}");
  assert.equal(toTex("y = pi/2 x"), "y=\\frac{\\pi}{2}x");
  assert.equal(toTex("y = x^(1/3)"), "y=x^{\\frac{1}{3}}");
  assert.equal(toTex("y = sqrt(x)"), "y=\\sqrt{x}");
  assert.equal(toTex("y = |x|"), "y=\\left|x\\right|");
  assert.equal(toTex("r = 1 + cos(θ)"), "r=1+\\cos\\left(\\theta\\right)");
  assert.equal(toTex("y <= x"), "y\\le x");
  assert.equal(toTex("y = x {x > 0}"), "y=x\\left\\lbrace x>0\\right\\rbrace ");
  assert.equal(toTex("y = (x+"), "y=(x+", "a line being written shows as it is");
});

test("what a math field writes reads as text a person would write", () => {
  for (const [tex, text] of [
    ["y=x^2+1", "y = x^2 + 1"], ["y=\\frac{x+1}{2}", "y = (x + 1)/2"], ["y=\\frac{1}{2x}", "y = 1/(2x)"], ["y=\\frac12x", "y = 1/2 x"], ["y=a\\sin\\left(x\\right)", "y = a sin(x)"],
    ["y=\\sin x", "y = sin x"], ["y=\\sqrt{x^2+1}", "y = sqrt(x^2 + 1)"], ["y=\\sqrt[3]{x}", "y = cbrt(x)"], ["y=\\left|x\\right|", "y = |x|"], ["y=e^{-x^2}", "y = e^(-x^2)"],
    ["y=x^{\\frac{1}{3}}", "y = x^(1/3)"], ["y\\le2x", "y <= 2x"], ["y\\ge x", "y >= x"], ["r=1+\\cos\\left(\\theta\\right)", "r = 1 + cos(θ)"], ["y=\\pi x", "y = π x"],
    ["y=x\\left\\lbrace0<x<5\\right\\rbrace", "y = x{0 < x < 5}"], ["\\left(2,3\\right)", "(2, 3)"], ["y=2\\cdot3", "y = 2 * 3"], ["y=a_1x", "y = a_1 x"], ["y=\\log_{2}\\left(x\\right)", "y = log_2(x)"],
    ["y=\\sin^{-1}\\left(x\\right)", "y = sin^-1(x)"], ["y=f^{\\prime}\\left(x\\right)", "y = f'(x)"], ["y=\\left\\lfloor x\\right\\rfloor", "y = floor(x)"], ["y=\\frac{\\placeholder{}}{2}", "y = /2"],
    ["y=\\left(x+1\\right.", "y = (x + 1"], ["y=x^2\\frac{1}{x}", "y = x^2(1)/x"], ["y=-x", "y = -x"], ["y=2-\\left(-x\\right)", "y = 2 - (-x)"], ["y=\\operatorname{abs}\\left(x\\right)", "y = abs(x)"],
  ]) assert.equal(fromTex(tex), text, tex);
});
