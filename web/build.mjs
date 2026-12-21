// Bundles the editor into ../Resources/web, with KaTeX's styles and fonts, so the app works offline.
import { build } from "esbuild";
import { cp, mkdir, rm, readdir, readFile } from "node:fs/promises";
const out = new URL("../Resources/web/", import.meta.url).pathname;

/**
 * Mends CodeMirror (6.44.3 and before). Reading what was typed, it leaves out the line break after something drawn below a
 * line, such as the equation being edited or a code block's result, so the next line would join that line. The tests
 * "editing one leaves the lines around it where they are" show whether a newer version still needs this.
 */
const mendLineBreaks = {
  name: "mend-line-breaks",
  setup(build) {
    build.onLoad({ filter: /@codemirror\/view\/dist\/index\.js$/ }, async ({ path }) => {
      const source = await readFile(path, "utf8"), before = "                            this.append(i.value);\n                    }\n                }\n";
      if (source.split(before).length != 2) throw new Error("@codemirror/view has changed: see mendLineBreaks in build.mjs");
      return { contents: source.replace(before, before.replace(/ {16}\}\n$/, "                    if (tile.breakAfter)\n                        this.lineBreak();\n                }\n")), loader: "js" };
    });
  },
};

await rm(out, { recursive: true, force: true });
await mkdir(out + "katex/fonts", { recursive: true });
await build({ entryPoints: ["src/editor.js"], plugins: [mendLineBreaks], bundle: true, minify: true, format: "iife", target: "safari18", outfile: out + "editor.js", logLevel: "warning" });
// Math fields for graph lines, loaded by a note only when it has a graph.
await build({ entryPoints: ["src/mathfield.js"], bundle: true, minify: true, format: "iife", target: "safari18", outfile: out + "mathlive.js", logLevel: "warning", legalComments: "none" });
await cp("node_modules/mathlive/LICENSE.txt", out + "mathlive-LICENSE.txt");
for (const file of ["editor.html", "print.html", "version.html", "style.css", "welcome.md"]) await cp("src/" + file, out + file);
await cp("node_modules/katex/dist/katex.min.css", out + "katex/katex.min.css");
for (const font of await readdir("node_modules/katex/dist/fonts")) if (font.endsWith(".woff2")) await cp("node_modules/katex/dist/fonts/" + font, out + "katex/fonts/" + font);
console.log("Built the editor into Resources/web");
