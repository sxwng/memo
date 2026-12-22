// Languages that are only colored: Memo shows their code but has no way to run it.
// Markdown isn't one of them: its headings and links would be taken for the note's own.
import { StreamLanguage } from "@codemirror/language";
import { cppLanguage } from "@codemirror/lang-cpp";
import { javascriptLanguage, jsxLanguage, tsxLanguage } from "@codemirror/lang-javascript";
import { csharp, dart, kotlin, objectiveC, scala } from "@codemirror/legacy-modes/mode/clike";
import { cmake } from "@codemirror/legacy-modes/mode/cmake";
import { diff } from "@codemirror/legacy-modes/mode/diff";
import { dockerFile } from "@codemirror/legacy-modes/mode/dockerfile";
import { fortran } from "@codemirror/legacy-modes/mode/fortran";
import { go } from "@codemirror/legacy-modes/mode/go";
import { haskell } from "@codemirror/legacy-modes/mode/haskell";
import { julia } from "@codemirror/legacy-modes/mode/julia";
import { lua } from "@codemirror/legacy-modes/mode/lua";
import { mathematica } from "@codemirror/legacy-modes/mode/mathematica";
import { oCaml } from "@codemirror/legacy-modes/mode/mllike";
import { octave } from "@codemirror/legacy-modes/mode/octave";
import { perl } from "@codemirror/legacy-modes/mode/perl";
import { powerShell } from "@codemirror/legacy-modes/mode/powershell";
import { rust } from "@codemirror/legacy-modes/mode/rust";
import { scheme } from "@codemirror/legacy-modes/mode/scheme";
import { shell } from "@codemirror/legacy-modes/mode/shell";
import { stex } from "@codemirror/legacy-modes/mode/stex";
import { toml } from "@codemirror/legacy-modes/mode/toml";
import { verilog } from "@codemirror/legacy-modes/mode/verilog";
import { vhdl } from "@codemirror/legacy-modes/mode/vhdl";
import { xml } from "@codemirror/legacy-modes/mode/xml";
import { yaml } from "@codemirror/legacy-modes/mode/yaml";

/** `mode`, with the names that match `words` colored as `kind`. Only names: a word in a string or comment stays as it is. */
const coloring = (mode, words, kind) => ({
  ...mode,
  token(stream, state) {
    const style = mode.token(stream, state);
    return /^(variable|builtin|def|keyword)/.test(style || "") && words.test(stream.current()) ? kind : style;
  },
});
const TYPES = /^[A-Z]/;
const SCHEME_FORMS = /^(define(-\w+)*|lambda|let(\*|rec\*?)?|if|cond|case|else|begin|and|or|when|unless|do|set!|quote|struct|require|provide|module)$/;

/** Assembly of any processor: which word is the instruction depends on its place in the line, not on a list. */
const assembly = {
  name: "assembly",
  startState: () => ({ comment: false, instruction: false }),
  token(stream, state) {
    if (stream.sol()) state.instruction = false;
    if (state.comment) {
      if (stream.skipTo("*/")) { stream.match("*/"); state.comment = false; } else stream.skipToEnd();
      return "comment";
    }
    if (stream.eatSpace()) return null;
    if (stream.match("/*")) { state.comment = true; return "comment"; }
    // # starts a comment, except in ARM, where #5 is a number.
    if (state.instruction && stream.match(/^#[+-]?(0x[\da-f]+|\d+)\b/i)) return "number";
    if (stream.match(/^(;|\/\/|#|@(?!\w+\b\s*(,|$)))/)) { stream.skipToEnd(); return "comment"; }
    if (stream.match(/^"(\\.|[^"\\])*"?/) || stream.match(/^'(\\.|[^'\\])+'/)) return "string";
    if (!state.instruction && stream.match(/^[\w.$@?]+:/)) return "labelName";
    if (stream.match(/^\$?[+-]?(0x[\da-f]+|0b[01]+|\d[\da-f]*h|\d+)\b/i)) return "number";
    if (stream.match(/^%[a-z]\w*/i)) return "typeName";
    if (stream.match(/^\.[a-z][\w.]*/i)) {
      if (state.instruction) return null;
      state.instruction = true;
      return "meta";
    }
    if (stream.match(/^[a-z_$][\w.$]*/i)) {
      if (state.instruction) return REGISTER.test(stream.current()) ? "typeName" : null;
      state.instruction = true;
      return "keyword";
    }
    stream.next();
    return null;
  },
  languageData: { commentTokens: { line: "#" } },
};
/** The registers of x86, ARM, RISC-V and MIPS. */
const REGISTER = /^([re]?([abcd]x|[sd]i|[sb]p|ip)|[abcd][lh]|[sd]il|[sb]pl|r\d+[bwd]?|[xyz]mm\d+|[cdefgs]s|[wxvqdsf]\d+|[wx]zr|sp|lr|pc|fp|\$?(zero|ra|gp|tp|at|[astkvf][stap]?\d+|sp|fp)|\$\d+)$/i;

/**
 * The first of `names` is what the menu writes. Only those with `listed` are in the menu, to keep it short;
 * the others work when their name is typed after the ```.
 */
const language = (label, names, mode, listed = false) => ({ id: names[0], label, names, language: mode.parser ? mode : StreamLanguage.define(mode), listed });
export const COLORED = [
  language("Assembly", ["asm", "assembly", "nasm", "s", "x86", "x86asm", "arm", "armasm", "riscv", "mips"], assembly, true),
  language("Go", ["go", "golang"], go, true),
  language("Haskell", ["haskell", "hs"], coloring(haskell, TYPES, "typeName"), true),
  language("JSON", ["json", "jsonc", "json5"], javascriptLanguage, true),
  language("Julia", ["julia", "jl"], julia, true),
  language("LaTeX", ["latex", "tex"], stex, true),
  language("MATLAB", ["matlab", "octave", "m"], coloring(octave, /^(function|break)$/, "keyword"), true),
  language("OCaml", ["ocaml", "ml", "mli"], coloring(oCaml, TYPES, "typeName"), true),
  language("Rust", ["rust", "rs"], rust, true),
  language("Shell", ["bash", "sh", "zsh", "shell"], shell, true),
  language("Verilog", ["verilog", "v", "systemverilog", "sv"], verilog, true),
  language("YAML", ["yaml", "yml"], yaml, true),
  language("C#", ["csharp", "c#", "cs"], csharp),
  language("C/C++ header", ["h", "hpp"], cppLanguage),
  language("CMake", ["cmake"], cmake),
  language("Dart", ["dart"], coloring(dart, /^(void|var|dynamic|late)$/, "keyword")),
  language("Diff", ["diff", "patch"], diff),
  language("Dockerfile", ["dockerfile", "docker"], dockerFile),
  language("Fortran", ["fortran", "f90", "f95"], coloring(fortran, /^(integer|real|complex|logical|character|double|precision)$/i, "typeName")),
  language("JSX", ["jsx"], jsxLanguage),
  language("Kotlin", ["kotlin", "kt", "kts"], kotlin),
  language("Lua", ["lua"], lua),
  language("Makefile", ["makefile", "make"], shell),
  language("Mathematica", ["mathematica", "wolfram", "wl"], coloring(mathematica, /^[a-z]/, "variable")),
  language("Objective-C", ["objectivec", "objective-c", "objc"], objectiveC),
  language("Perl", ["perl", "pl"], coloring(perl, /^(my|our|local)$/, "keyword")),
  language("PowerShell", ["powershell", "ps1"], powerShell),
  language("Scala", ["scala"], scala),
  language("Scheme", ["scheme", "racket", "rkt", "scm"], coloring(scheme, SCHEME_FORMS, "keyword")),
  language("TOML", ["toml"], toml),
  language("TSX", ["tsx"], tsxLanguage),
  language("VHDL", ["vhdl", "vhd"], vhdl),
  language("XML", ["xml", "svg"], xml),
];
