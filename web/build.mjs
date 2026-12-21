// Bundles the editor into ../Resources/web, with KaTeX's styles and fonts, so the app works offline.
import { build } from "esbuild";
import { cp, mkdir, rm, readdir } from "node:fs/promises";
const out = new URL("../Resources/web/", import.meta.url).pathname;
await rm(out, { recursive: true, force: true });
await mkdir(out + "katex/fonts", { recursive: true });
await build({ entryPoints: ["src/editor.js"], bundle: true, minify: true, format: "iife", target: "safari18", outfile: out + "editor.js", logLevel: "warning" });
// Math fields for graph lines, loaded by a note only when it has a graph.
await build({ entryPoints: ["src/mathfield.js"], bundle: true, minify: true, format: "iife", target: "safari18", outfile: out + "mathlive.js", logLevel: "warning", legalComments: "none" });
await cp("node_modules/mathlive/LICENSE.txt", out + "mathlive-LICENSE.txt");
for (const file of ["editor.html", "print.html", "version.html", "style.css", "welcome.md"]) await cp("src/" + file, out + file);
await cp("node_modules/katex/dist/katex.min.css", out + "katex/katex.min.css");
for (const font of await readdir("node_modules/katex/dist/fonts")) if (font.endsWith(".woff2")) await cp("node_modules/katex/dist/fonts/" + font, out + "katex/fonts/" + font);
console.log("Built the editor into Resources/web");
