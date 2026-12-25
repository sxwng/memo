// Definitions with ::, and finding where their terms are used.
import test from "node:test";
import assert from "node:assert/strict";
import { splitDefinition, definitionsIn, Terms, usesIn } from "../src/terms.js";
import { renderMath } from "../src/math.js";

const make = (notes, path = "Math/Now", old = false) => new Terms(Object.entries(notes).flatMap(([p, text], i) => definitionsIn(text).map((d) => ({ ...d, path: p, created: old ? i : 0 }))), path);
const words = (terms, text) => terms.inText(text).map((u) => text.slice(u.from, u.to));
const maths = (terms, tex) => terms.inMath(tex).parts.map((u) => tex.slice(u.from, u.to));
const from = (terms, text) => terms.inText(text).map((u) => terms.get(u.id)[0].path);

test("which lines define something", () => {
  const names = (line) => splitDefinition(line)?.names ?? null;
  assert.deepEqual(names("Eigenvalue:: a number"), ["Eigenvalue"]);
  assert.deepEqual(names("Eigenvalue :: a number"), ["Eigenvalue"]);
  assert.deepEqual(names("Eigenvalue::"), ["Eigenvalue"]);
  assert.deepEqual(names("- **Eigenvalue**, $\\lambda$:: x"), ["Eigenvalue", "$\\lambda$"]);
  assert.deepEqual(names("2. `map`, f(a, b), $g(a, b)$:: x"), ["map", "f(a, b)", "$g(a, b)$"]);
  for (const text of ["std::vector is a list", "Use String::length", "a:::b", "::: note", ":: x", "`a:: b` c", "$a:: b$ c", "# Title:: x", "> quote:: x", "| a:: b |", "[-] todo:: x", "x::y:z", "In this very long sentence about nothing at all we have:: x", ", :: x", "[A link]:: x", "fe80::1 is an address"]) assert.equal(names(text), null, text);
  const line = "- Slope , $m$ ::  steep", d = splitDefinition(line);
  assert.deepEqual([line.slice(d.from, d.to), line.slice(d.at, d.at + 2), line.slice(d.body)], ["Slope , $m$", "::", "steep"]);
});

test("words with a | between them are terms of their own with the same meaning", () => {
  const terms = (line) => splitDefinition(line)?.terms ?? null;
  assert.deepEqual(terms("One-to-one|Injective:: x"), [["One-to-one"], ["Injective"]]);
  assert.deepEqual(terms("- **Kernel**, $k$ | Null space, $N$|`null` ::"), [["Kernel", "$k$"], ["Null space", "$N$"], ["null"]]);
  assert.deepEqual(terms("**one|two**:: x"), [["one"], ["two"]]);
  assert.deepEqual(terms("==🟣one|two==:: x"), [["one"], ["two"]]);
  for (const [line, name] of [["$|x|$:: x", "$|x|$"], ["P(A|B):: x", "P(A|B)"], ["`a|b`:: x", "a|b"], ["Norm |x|:: x", "Norm |x|"], ["a || b:: x", "a || b"], ["one|:: x", "one|"], ["one\\|two:: x", "one\\|two"]]) assert.deepEqual(terms(line), [[name]], line);
  for (const line of ["|one|two:: x", "one|two::x", "one|[two]:: x", "one|a much too long sentence that goes on and on:: x"]) assert.equal(terms(line), null, line);
  const text = "One-to-one|Injective:: no two inputs share an output, so injective\n    more on one-to-one\nAn injective map is one-to-one.";
  const own = definitionsIn(text);
  assert.deepEqual(own.map((d) => [d.names, d.line, d.last]), [[["One-to-one"], 1, 2], [["Injective"], 1, 2]]);
  assert.equal(own[0].body, own[1].body);
  const mine = own.map((d) => ({ ...d, path: "N", created: 0 })), all = new Terms(mine, "N"), uses = usesIn(text.split("\n"), all, mine, () => false);
  assert.deepEqual([...uses].map(([n, u]) => [n, u.words.map((w) => (w.first ? "!" : "") + all.get(w.id)[0].names[0])]), [[1, []], [2, []], [3, ["!Injective", "!One-to-one"]]], "neither is marked in their own meaning");
});

test("terms that share a line are one place on a card", () => {
  const terms = make({ "Math/A": "Vertex|Vertices:: a corner\nPythagoras|Right triangles:: $a^2 + b^2 = c^2$", "Math/B": "Vertex:: a point" });
  const at = (id) => terms.get(id).map((d) => [d.path, d.names[0]]);
  assert.deepEqual(at(terms.inText("vertices")[0].id), [["Math/A", "Vertex"], ["Math/B", "Vertex"]]);
  assert.deepEqual(at(terms.inMath("a^2+b^2=c^2").whole), [["Math/A", "Pythagoras"]]);
});

test("how far a meaning goes", () => {
  const body = (text) => definitionsIn(text)[0]?.body;
  assert.equal(body("A thing:: one\nafter"), "one");
  assert.equal(body("A thing:: one\n    two\n\n    three\nafter"), "one\ntwo\n\nthree");
  assert.equal(body("A thing::\n    two\n        deeper"), "two\n    deeper");
  assert.equal(body("Chain rule::\n$$\na\n$$\nafter"), "$$\na\n$$");
  assert.equal(body("A thing:: one\n\n$$\na\n$$"), "one", "after an empty line it is something else");
  assert.equal(body("A thing:: one\n```graph\ny = x\n\nz = 1\n```\n![Graph](imgs/n_graph1.png)\nafter"), "one\n```graph\ny = x\n\nz = 1\n```\n![Graph](imgs/n_graph1.png)");
  assert.equal(body("- A thing:: one\n    - two\n- B"), "one\n- two");
  assert.deepEqual(definitionsIn("```\nA:: b\n```\n$$\nB:: c\n$$\nOne:: 1\nTwo:: 2").map((d) => [d.names[0], d.line, d.last]), [["One", 7, 7], ["Two", 8, 8]]);
  assert.deepEqual(definitionsIn("Outer one:: a\n    Inner one:: b").map((d) => d.names[0]), ["Outer one", "Inner one"]);
  assert.doesNotThrow(() => definitionsIn("Open:: a\n```\nnever closed"));
});

test("words match in any capitals and in the plural, but abbreviations exactly", () => {
  const terms = make({ "Math/A": "Eigenvalue:: x\nEigenvalue decomposition:: x\nBasis:: x\nMatrix:: x\nClass:: x\nSET, DNA:: x\nBayes' theorem:: x\nWell-known term:: x\nCategory:: x\nCase:: x\nC++:: x\nVertices:: x" });
  assert.deepEqual(words(terms, "An EIGENVALUE? No: eigenvalues, Eigenvalue."), ["eigenvalues", "Eigenvalue"]);
  assert.deepEqual(words(terms, "the eigenvalue decompositions of matrices and a basis, bases"), ["eigenvalue decompositions", "matrices", "basis", "bases"]);
  assert.deepEqual(words(terms, "a set, SET, SETs, set of DNA"), ["SET", "SETs", "DNA"]);
  assert.deepEqual(words(terms, "Bayes’ theorem, well–known terms, categories, classes, cases, C++, one vertex"), ["Bayes’ theorem", "well–known terms", "categories", "classes", "cases", "C++", "vertex"]);
  assert.deepEqual(words(terms, "eigenvaluesque subclass classic matrixes theorem"), ["matrixes"]);
  assert.deepEqual(words(terms, ""), []);
});

test("symbols match however they are typed, and only as themselves", () => {
  const terms = make({ "Math/A": "$\\sigma$:: x\n$\\bar{x}$:: x\n$x_i$:: x\n$\\mathbf{F}$:: x\nn, T, d:: x\n$f(x)$:: x\n$\\otimes$, $\\int$:: x\nLength, $\\ell$:: x" });
  assert.deepEqual(maths(terms, "\\sigma^2 + \\bar x + x_{i} + \\mathbf F"), ["\\sigma", "\\bar x", "x_{i}", "\\mathbf F"]);
  assert.deepEqual(maths(terms, "x + \\hat{\\sigma} + \\text{n and } \\mathrm{n} + x_j + F"), []);
  assert.deepEqual(maths(terms, "\\frac{1}{n}\\sum_{k=1}^n A^T \\, dx + T + d + \\frac n2"), ["{n}", "n", "T", "d", "n"]);
  assert.deepEqual(maths(terms, "f(x) = a \\otimes \\int_0^1 f (x)"), ["f(x)", "\\otimes", "\\int", "f (x)"]);
  assert.deepEqual(words(terms, "n and T and d, a length"), ["length"], "a letter is a symbol, not a word");
  for (const broken of ["\\frac{", "}", "\\bar", "x_", "\\left", "\\sqrt[3", "\\text{", "{", "\\"]) assert.doesNotThrow(() => { terms.inMath(broken); terms.drawMath(broken, false); }, broken);
});

test("a whole equation that was defined", () => {
  const terms = make({ "Math/A": "Pythagorean theorem:: $a^2 + b^2 = c^2$.\n$E = mc^2$:: energy\nEigen equation::\n$$\nA v = \\lambda v\n$$\n$c$:: a side\nSmall:: $x$" });
  const whole = (tex) => terms.get(terms.inMath(tex).whole)[0]?.names[0];
  assert.equal(whole("a^{2}+b^{2} = c^{2}"), "Pythagorean theorem");
  assert.equal(whole("E=m c^2,"), "$E = mc^2$");
  assert.equal(whole("Av=\\lambda v"), "Eigen equation");
  assert.equal(whole("a^2+b^2"), undefined);
  assert.equal(whole("x"), undefined, "a meaning that is only a symbol doesn't name it");
  assert.deepEqual(maths(terms, "a^2+b^2=c^2"), ["c"], "its symbols keep their own");
});

test("the nearest definition comes first, and symbols stay in their course", () => {
  const notes = { "Stats/Old": "Normal, $\\sigma$:: spread", "Math/B/Deep": "Normal, $\\sigma$:: b", "Math/A/Near": "Normal:: a", "Loose": "Only here, $\\mu$:: x" };
  assert.deepEqual(from(make(notes, "Math/A/Now"), "normal"), ["Math/A/Near"]);
  assert.deepEqual(make(notes, "Math/A/Now").get(make(notes, "Math/A/Now").inText("normal")[0]?.id), [], "an id belongs to the terms that made it");
  assert.deepEqual(from(make(notes, "Math/Top"), "normal, only here"), ["Math/A/Near", "Loose"], "two folders as near: by name when made together");
  assert.deepEqual(from(make(notes, "Stats/Now"), "normal"), ["Stats/Old"]);
  const symbol = (path, tex) => { const t = make(notes, path); return t.inMath(tex).parts.map((p) => t.get(p.id).map((d) => d.path)); };
  assert.deepEqual(symbol("Math/Now", "\\sigma"), [["Math/B/Deep"]]);
  assert.deepEqual(symbol("Physics/Now", "\\sigma"), []);
  assert.deepEqual(symbol("Other loose", "\\mu"), [["Loose"]]);
  const same = make({ "Math/Z": "Kernel:: old", "Math/A": "Kernel:: new" }, "Math/Now", true);
  assert.deepEqual(same.get(same.inText("kernel")[0].id).map((d) => d.path), ["Math/Z", "Math/A"], "the oldest note first");
});

test("marking an equation never moves anything in it", () => {
  const symbols = ["\\sigma", "x", "i", "n", "f", "V", "\\bar{x}", "\\mathbf{F}", "\\int", "\\sum", "\\otimes", "=", "\\nabla", "f(x)", "x_i", "A^T", "2", "\\lambda", "\\sin", "\\to", "\\infty", "\\cdot", "\\partial", "v"];
  const equations = ["\\sigma^2 = \\frac{1}{n}\\sum_{i=1}^n (x_i - \\bar{x})^2", "x_i^2 + V^2_f", "f'(x) = \\lim_{x\\to\\infty} f(x)", "\\int_0^\\infty e^{-x} \\, dx", "\\nabla \\cdot \\mathbf F = \\frac{\\partial f}{\\partial x}", "a \\otimes b = \\sqrt[n]{x}", "\\frac12 \\sqrt n", "\\left( \\frac{x}{n} \\right)^2", "\\begin{pmatrix} x & n \\\\ i & f \\end{pmatrix} v = \\lambda v", "x &= n \\\\ f &= i", "|x|^{n^2} \\sin x", "\\underbrace{x + n}_{f}", "\\overline{x n} + \\hat f_i", "A^T x", "\\begin{cases} x & n > 2 \\\\ i \\end{cases}", "\\textcolor{red}{x} + n", "x_{i_n}^{f'}"];
  const terms = make({ "Math/A": symbols.map((s) => `$${s}$:: m`).join("\n") });
  const bare = (html) => (html.replace(/<span class="katex-mathml">[^]*?<\/math><\/span>/g, "").match(/(?:margin-(?:left|right)|height|vertical-align|top|width):[^;"]+/g) || []).join();
  const text = (html) => html.replace(/<[^>]+>/g, "");
  let marked = 0;
  for (const tex of equations) for (const display of [false, true]) {
    if (tex.includes("&=") && !display) continue; // KaTeX can't draw that in a line of text
    const plain = renderMath(tex, display), out = terms.drawMath(tex, display).html;
    assert.equal(bare(out), bare(plain), tex); assert.equal(text(out), text(plain), tex);
    assert.doesNotMatch(out, /#f0/, tex);
    if (out.includes("data-term")) marked++;
  }
  assert.equal(marked, (equations.length - 1) * 2 - 1, "all but the one with colors of its own");
  const one = make({ "Math/A": "$\\lambda$:: x" }).drawMath("\\lambda^2 + \\lambda_i", false).html;
  assert.deepEqual([...one.matchAll(/data-term="\d+">([^<]*)/g)].map((m) => m[1]), ["λ", "λ"], "not the exponent");
  assert.match(terms.drawMath("\\int_0^1 x", true).html, /data-term="\d+">∫/);
  assert.match(terms.drawMath("\\sum_i x", true).html, /data-term="\d+">∑/);
});

test("the first use under each heading", () => {
  const text = "Kernel, $k$:: what a kernel sends to $k$\nThe kernel and kernel of $k$ and $k$\n# Two kernel\nkernels `kernel` [kernel](x) [kernel] [see kernel]\n```\nkernel\n```\n| kernel |\n$$\nk\n$$";
  const own = definitionsIn(text).map((d) => ({ ...d, path: "N", created: 0 })), terms = new Terms(own, "N");
  const uses = usesIn(text.split("\n"), terms, terms.definitions, (t) => t == "kernel");
  const shown = [...uses].map(([n, u]) => [n, u.words.map((w) => (w.first ? "!" : "") + text.split("\n")[n - 1].slice(w.from, w.to)), [...u.math.values()].map((s) => s.size)]);
  assert.deepEqual(shown, [[1, [], [0]], [2, ["!kernel", "kernel"], [1, 0]], [3, ["kernel"], []], [4, ["!kernels", "kernel"], []], [8, [], []], [9, [], [1]]]);
  // Every use counts for the list of a page's terms, those in headings and tables too.
  assert.deepEqual([...uses].map(([n, u]) => [n, u.ids.length]), [[1, 1], [2, 4], [3, 1], [4, 2], [8, 1], [9, 1]]);
});

test("long notes with many definitions stay quick", () => {
  const many = {};
  for (let i = 0; i < 40; i++) many[`Math/${i}`] = Array.from({ length: 50 }, (_, j) => `Term${String.fromCharCode(97 + j % 26)}x number${i}, $a_{${i * 50 + j}}$:: meaning`).join("\n");
  let t = performance.now();
  const terms = make(many), lines = Array.from({ length: 5000 }, (_, i) => `line ${i} about termax number${i % 40} and $a_{${i % 2000}}^2$ with other words`);
  const built = performance.now() - t; t = performance.now();
  const uses = usesIn(lines, terms, [], () => false);
  const first = performance.now() - t; t = performance.now();
  usesIn(lines, terms, [], () => false);
  const again = performance.now() - t;
  assert.equal(uses.size, 5000);
  console.log(`# built ${built.toFixed()} ms, first ${first.toFixed()} ms, after a key ${again.toFixed()} ms`);
  assert.ok(built < 1500 && first < 1500 && again < 60, `${built} ${first} ${again}`);
});
