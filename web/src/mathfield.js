// The math fields that graph lines are typed in (MathLive). Built into a file of its own, mathlive.js, which a note
// loads only once it has a graph, so notes without one open as fast as before.
import { MathfieldElement } from "mathlive";

MathfieldElement.fontsDirectory = new URL("katex/fonts/", document.baseURI).href; // the same fonts the notes' math uses
MathfieldElement.soundsDirectory = null;
MathfieldElement.keypressSound = null;
MathfieldElement.plonkSound = null;

const fn = (name, tex = "\\" + name) => [name, tex];
/** What typing a word turns into. Only what a graph understands, so that typing letters stays typing letters. */
const SHORTCUTS = Object.fromEntries([
  ...["sin", "cos", "tan", "sec", "csc", "cot", "sinh", "cosh", "tanh", "arcsin", "arccos", "arctan", "ln", "log", "exp", "min", "max"].map((n) => fn(n)),
  ["sqrt", "\\sqrt{#?}"], ["cbrt", "\\sqrt[3]{#?}"], ["abs", "\\left|#?\\right|"], ["floor", "\\left\\lfloor #?\\right\\rfloor"], ["ceil", "\\left\\lceil #?\\right\\rceil"],
  ["mod", "\\operatorname{mod}"], ["sign", "\\operatorname{sign}"], ["round", "\\operatorname{round}"],
  ...["alpha", "beta", "gamma", "delta", "epsilon", "theta", "lambda", "mu", "pi", "rho", "sigma", "tau", "phi", "omega"].map((n) => fn(n)),
  ["<=", "\\le"], [">=", "\\ge"],
]);

/** A new field in `parent`, set up for a graph line. (A field takes its settings only once it is in the page.) */
export function makeField(parent, { closePairs = true } = {}) {
  const field = new MathfieldElement();
  parent.appendChild(field);
  field.mathVirtualKeyboardPolicy = "manual";
  field.menuItems = [];
  field.popoverPolicy = "off";
  field.environmentPopoverPolicy = "off";
  field.inlineShortcuts = SHORTCUTS;
  field.smartFence = closePairs;
  field.smartMode = false;
  field.removeExtraneousParentheses = true;
  // Escape, Return and the arrows out of the field are the graph's; ⌘Z is the note's.
  field.keybindings = field.keybindings.filter((k) => !/^\[(Escape|Return|Enter)\]$/.test(k.key) && !/undo|redo/.test(JSON.stringify(k.command)));
  return field;
}
globalThis.memoMath = { makeField };
