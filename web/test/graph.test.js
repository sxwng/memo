// What graph blocks understand, and the points they work out.
import test from "node:test";
import assert from "node:assert/strict";
import { readGraph, splitGraph, joinGraph, sampleCurve, samplePath, sampleZero, surfaceMesh, zeroMesh, patchMesh, tubeMesh, ballMesh, tickStep, ticks, tickLabel, DEFAULT_VIEW } from "../src/graph-math.js";

const read = (source) => { const { lines, view } = splitGraph(source); return readGraph(lines, view); };
const last = (source) => read(source).items.at(-1);
const near = (a, b, by = 1e-9) => assert.ok(Math.abs(a - b) <= by * Math.max(1, Math.abs(b)), `${a} should be ${b}`);
/** The value of an expression, with x = 2, y = 3 unless told otherwise. */
const value = (text, s = { x: 2, y: 3 }) => { const item = last(text); assert.equal(item.error, null, `${text}: ${item.error}`); return item.run(s); };

test("arithmetic, in the usual order", () => {
  for (const [text, want] of [["1 + 2*3", 7], ["2^3^2", 512], ["-2^2", -4], ["(-2)^2", 4], ["2^-1", 0.5], ["6/2*3", 9], ["1 - 2 - 3", -4], ["-x^2", -4], ["2 - -3", 5], ["5!", 120], ["3!!", 720], [".5 + 1e2", 100.5], ["7 − 2 × 3 ÷ 6", 6], ["2**3", 8]]) near(value(text), want);
});

test("things next to each other multiply", () => {
  for (const [text, want] of [["2x", 4], ["2x^2", 8], ["xy", 6], ["2(x+1)", 6], ["(x+1)(x-1)", 3], ["x(x+1)", 6], ["2pi", 2 * Math.PI], ["3sin(x)", 3 * Math.sin(2)], ["2xsin(x)", 4 * Math.sin(2)], ["x|y|", 6], ["2|x-5|x", 12], ["4x/2", 4], ["xe^x", 2 * Math.exp(2)]]) near(value(text), want);
  near(value("a = 4\nax"), 8);
  near(value("a = 4\na(x+1)"), 12);
});

test("functions, with and without parentheses", () => {
  for (const [text, want] of [
    ["sin x", Math.sin(2)], ["sin 2x", Math.sin(4)], ["sin x + 1", Math.sin(2) + 1], ["sin^2(x)", Math.sin(2) ** 2], ["sin(x)^2", Math.sin(2) ** 2], ["sin^-1(x/4)", Math.asin(0.5)], ["arctan(x)", Math.atan(2)],
    ["ln(e^x)", 2], ["log(1000)", 3], ["log_2(8)", 3], ["log_{2}(8)", 3], ["log(8, 2)", 3], ["sqrt(x + 2)", 2], ["sqrt x", Math.sqrt(2)], ["|x - 5|", 3], ["||x| - 5|", 3], ["abs(-x)", 2], ["max(x, y, 1)", 3], ["mod(-1, 3)", 2], ["floor(2.7)", 2], ["(-8)^(1/3)", -2], ["(-8)^(2/3)", 4], ["cbrt(-8)", -2], ["0.5!", 0.886226925452758],
  ]) near(value(text), want, 1e-9);
});

test("what each line draws", () => {
  for (const [text, draws, space] of [
    ["y = x^2", "curve", "both"], ["x = y^2", "curve", "both"], ["x^2 - 1", "curve", "2d"], ["y = 3", "curve", "both"], ["x = 2", "curve", "both"], ["f(x) = x^2", "curve", "2d"], ["x^2 + 1 = y", "curve", "both"],
    ["x^2 + y^2 = 9", "implicit", "both"], ["y^2 = x^3 - x", "implicit", "both"], ["xy = 1", "implicit", "both"], ["y = sin(xy)", "implicit", "both"], ["y > x", "area", "2d"], ["0 < x < 5", "area", "2d"], ["x^2 + y^2 <= 4", "area", "2d"],
    ["r = 1 + cos(θ)", "polar", "2d"], ["r = theta", "polar", "2d"], ["r = 2", "polar", "2d"], ["(2, 3)", "point", "both"], ["(cos(t), sin(t))", "path", "both"], ["(cos t, sin t, t/5)", "path", "3d"], ["(1, 2, 3)", "point", "3d"],
    ["z = x^2 - y^2", "surface", "3d"], ["sin(x)cos(y)", "surface", "3d"], ["g(x, y) = x y", "surface", "3d"], ["z = 1", "surface", "3d"], ["x^2 + y^2 + z^2 = 9", "implicit", "3d"], ["(cos(u)sin(v), sin(u)sin(v), cos(v))", "patch", "3d"],
  ]) {
    const item = last(text);
    assert.deepEqual([item.error, item.draws, item.space], [null, draws, space], text);
  }
  assert.equal(last("2 + 3").kind, "result");
  assert.equal(last("// a note").kind, "note");
});

test("values, sliders and functions, in any order", () => {
  const g = read("y = a x + b\nb = 2a + 1\na = 3 [0, 10]\n");
  assert.deepEqual(g.items.map((i) => i.error), [null, null, null]);
  near(g.items[0].run({ x: 2 }), 13);
  assert.deepEqual(g.items[2].slider, { value: 3, min: 0, max: 10, step: 0, ranged: true });
  g.values.a = 1; g.settle();
  near(g.items[0].run({ x: 2 }), 5, 1e-9); // moving a slider also moves what depends on it
  assert.deepEqual(last("a = -25").slider, { value: -25, min: -25, max: 10, step: 0, ranged: false });
  assert.equal(last("a = 1 [0, 5, 0.5]").slider.step, 0.5);
  assert.equal(last("a = 1 [5, 0]").slider.ranged, false);
  near(value("f(x) = x^2\nf(x + 1) + 1"), 10);
  near(value("y = f(3)\nf(x) = g(x) + 1\ng(x) = 2x\nf(x)"), 5);
  near(value("h(a, b) = a - b\nh(x, 1)"), 1);
  near(value("rate = 5\nrate x"), 10);
  near(value("a_1 = 4\na_1 x"), 8);
  near(value("k = 2\nf(x) = k x^2\nf'(x)"), 8, 1e-6);
  near(value("f(x) = x^3\nf''(x)"), 12, 1e-3);
});

test("mistakes are explained, and don't break the other lines", () => {
  for (const [text, part] of [
    ["y = q x", "q has no value yet"], ["y = (x", "Missing “)”"], ["y = x +", "missing at the end"], ["y = x)", "wrong place"], ["y = 2 $ x", "can't be used"], ["y = sin", "parentheses"], ["y = * 2", "wrong place"], ["a = a + 1", "defined by itself"],
    ["f(x) = f(x) + 1", "defined by itself"], ["pi = 3", "already has a value"], ["a = x", "can't depend on x"], ["f(x) = x\ny = f", "Write f(x)"], ["f(x) = x\ny = f(1, 2)", "takes 1 value"], ["y = max()", "wrong place"], ["1 < 2", "nothing to draw"], ["z > x", "only be drawn in 2D"],
    ["x = y = 2", "one ="], ["(1, 2, 3, 4)", "two or three"], ["(x, 1)", "use t"], ["y = x {", "go at the end"], ["y = x {5}", "isn't a condition"], ["a = 1\na = 2", "already has a value"], ["y = t", "Use x"], ["2 + (1, 2)", "inside a calculation"], ["y = mod(x)", "takes 2 values"], ["|x", "Missing “|”"],
  ]) assert.ok(last(text).error?.includes(part), `${text}: ${last(text).error}`);
  assert.equal(last("y = q x").missing, "q");
  const g = read("y = (\ny = x^2\nb = c\ny = b x");
  assert.deepEqual(g.items.map((i) => !!i.error), [true, false, true, true]);
});

test("never breaks, whatever is typed", () => {
  let seed = 3;
  const pick = (list) => { seed = (seed + 0x6d2b79f5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return list[((t ^ (t >>> 14)) >>> 0) % list.length]; };
  const parts = ["x", "y", "z", "t", "u", "r", "θ", "a", "f", "f(x)", "=", "=", "<", ">=", "(", ")", "|", ",", "+", "-", "*", "/", "^", "!", "{", "}", "[", "]", "2", "0.5", " ", "sin", "log_", "pi", "_", "'", "#red", "é", "\n", "view:"];
  for (let n = 0; n < 20000; n++) {
    const source = Array.from({ length: 1 + (n % 14) }, () => pick(parts)).join(""), g = read(source);
    for (const i of g.items) { assert.ok(i.error || i.kind, `${JSON.stringify(source)} says nothing`); if (i.run) i.run({ x: 1, y: 1, theta: 1 }); }
  }
});

test("the text of a graph survives being read and written", () => {
  const source = "y = x^2 #red\na = 1 [0, 5]\nz = x #blue #hidden\n// note\nview: 3d  x -5 5  y -5 5  z -2 2  turn 10  tilt 20  height 400";
  const { lines, view } = splitGraph(source);
  assert.deepEqual(lines[0], { text: "y = x^2", color: "red", hidden: false });
  assert.deepEqual(lines[2], { text: "z = x", color: "blue", hidden: true });
  assert.deepEqual([view.mode, view.x, view.z, view.turn, view.height], ["3d", [-5, 5], [-2, 2], 10, 400]);
  assert.equal(joinGraph(lines, view), source);
  assert.equal(splitGraph("y = x").view, null);
  assert.deepEqual(splitGraph("view: 2d x 5 1 y nonsense height 99999").view, { ...DEFAULT_VIEW, mode: "2d", height: 900 });
  assert.equal(read("z = x").mode, "3d");
  for (const text of ["y", "x y", "f(a, b) = a b", "y = x", "x^2 + y^2 = 1", ""]) assert.equal(read(text).mode, "2d", text);
  for (const text of ["x^2 + z^2 = 1", "(1, 2, 3)", "(u, v, u v)", "(t, t, t)"]) assert.equal(read(text).mode, "3d", text);
  assert.equal(read("z = x\nview: 2d").mode, "2d");
  assert.equal(read("z = x\nview: 2d").items[0].elsewhere, "3d");
});

const curve = (text, from = -10, to = 10) => { const item = last(text); return sampleCurve((x) => item.run({ x }), from, to, 600, 12); };
test("curves break where they jump, and only there", () => {
  assert.equal(curve("y = x^2").length, 1);
  assert.equal(curve("y = x^9").length, 1, "steep is not a jump");
  assert.equal(curve("y = 1000 sin(x)").length, 1);
  assert.equal(curve("y = 1/x").length, 2);
  assert.equal(curve("y = tan(x)", -3, 3).length, 3);
  assert.equal(curve("y = floor(x)", 0.5, 3.5).length, 4);
  assert.equal(curve("y = sign(x)").filter((l) => l.length > 3).length, 2);
  const [root] = curve("y = sqrt(x)");
  near(root[0][0], 0, 1e-5); near(root[0][1], 0, 1e-2);
  assert.equal(curve("y = sqrt(-1 - x^2)").length, 0);
  assert.equal(curve("y = ln(x)").length, 1);
});

test("equations are found where they are, without false lines", () => {
  const zero = (text, n = 120) => { const item = last(text); return sampleZero(item.implicit, [-6, 6], [-6, 6], n, n, item.test); };
  const circle = zero("x^2 + y^2 = 9");
  assert.ok(circle.length > 100);
  for (const [a, b] of circle) near(Math.hypot(a, b), 3, 1e-3);
  assert.ok(zero("x^2 + y^2 = 9 {x > 0}").every(([a]) => a > -0.1));
  for (const [a, b] of zero("y cos(x) = sin(x)")) near(b, Math.tan(a), 0.02);
  assert.ok(zero("y = tan(x)").every(([a, b, c, d]) => Math.abs(b - d) < 0.3 && Math.abs(Math.cos(a)) > 0.1), "no walls where tan jumps");
  assert.equal(zero("x^2 + y^2 = -1").length, 0);
  assert.ok(zero("x = y {0 < x < 2}").length > 10);
});

test("conditions limit a curve, and set the range of t", () => {
  const limited = last("y = x {0 < x < 3}");
  assert.deepEqual([-1, 1, 4].map((x) => limited.test({ x })), [false, true, false]);
  const arc = last("(cos(t), sin(t)) {0 < t < pi}");
  near(arc.t.to({}), Math.PI); near(arc.t.from({}), 0);
  const open = last("(t, t) {t > -2}");
  near(open.t.from({}), -2); near(open.t.to({}), 2 * Math.PI);
  const back = last("a = 4\n(t, t) {a > t >= 1}");
  near(back.t.from({}), 1); near(back.t.to({}), 4);
  assert.equal(samplePath((t) => [t, 1 / t], -1, 1, 100).length, 2, "broken at zero");
});

test("shapes in space", () => {
  const view = { ...DEFAULT_VIEW, x: [-4, 4], y: [-4, 4], z: [-4, 4] };
  const check = (m, what) => { assert.equal(m.points.length, m.normals.length); assert.equal(m.points.length % 9, 0); assert.ok(m.points.length > 900, what); assert.ok(m.points.every(Number.isFinite) && m.normals.every(Number.isFinite), what); };
  const sphere = zeroMesh(last("x^2 + y^2 + z^2 = 9").implicit, view);
  check(sphere, "sphere");
  for (let i = 0; i < sphere.points.length; i += 3) near(Math.hypot(...sphere.points.slice(i, i + 3)), 0.75, 0.02);
  const bowl = surfaceMesh(last("z = x^2").run, view);
  check(bowl, "bowl");
  assert.ok(bowl.lines.length > 100);
  check(surfaceMesh(last("z = 1/x").run, view), "jump");
  assert.ok(surfaceMesh(last("z = sqrt(x)").run, view).points.filter((_, i) => i % 3 == 0).every((x) => x >= -1e-9));
  const ball = last("(cos(u)sin(v), sin(u)sin(v), cos(v)) {0<v<pi}");
  check(patchMesh(ball.at, ball.u, ball.v, view), "patch");
  check(tubeMesh(samplePath((t) => [Math.cos(t), Math.sin(t), t / 5], 0, 6, 100), view), "tube");
  check(ballMesh([1, 2, 3], view), "ball");
  assert.equal(zeroMesh(last("x^2 + y^2 + z^2 = -1").implicit, view).points.length, 0);
});

test("numbers along the axes", () => {
  assert.deepEqual([tickStep(20, 10), tickStep(1, 10), tickStep(37, 8), tickStep(0.003, 6)].map((n) => Number(n.toPrecision(3))), [2, 0.1, 5, 0.0005]);
  assert.deepEqual(ticks([-1, 1], 0.5), [-1, -0.5, 0, 0.5, 1]);
  assert.deepEqual([tickLabel(0.30000000000000004, 0.1), tickLabel(-2, 1), tickLabel(2e7, 1e7), tickLabel(0, 1), tickLabel(150, 50)], ["0.3", "−2", "2e7", "0", "150"]);
});
