// Which definitions the open note sees, and where it uses them. Worked out again only when its text or they change.
import { definitionsIn, defining, Terms, usesIn } from "./terms.js";
import { context } from "./context.js";

const owns = new WeakMap(), uses = new WeakMap();
const NONE = [];
let current = null; // {terms, own, key, others}

/** Reads what the app knows of the definitions in all notes: {path, line, source, created}. */
export function readDefinitions(list) {
  return list.flatMap(({ path, line, source, created }) => {
    const [first] = definitionsIn(source);
    return first?.line == 1 ? [{ path, created, names: first.names, body: first.body, line, last: line + first.last - 1 }] : [];
  });
}

/** The definitions this note can see, its own as they are being typed. */
export function termsOf(doc) {
  const { on } = defining, others = on ? context.definitions : NONE;
  let own = on ? owns.get(doc) : NONE;
  if (!own) owns.set(doc, (own = definitionsIn(doc.toString())));
  // What its own say only matters here when it is an equation, which then stands for it.
  const key = context.path + "\n" + own.map((d) => d.names.join(",") + (d.body[0] == "$" ? "=" + d.body : "")).join("\n");
  if (current && current.key == key && current.others == others) {
    if (current.doc != doc) own.forEach((d, i) => Object.assign(current.own[i], d));
  } else {
    const mine = own.map((d) => ({ ...d, path: context.path, created: 0 }));
    const terms = new Terms([...mine, ...others.filter((d) => d.path != context.path)], context.path);
    current = { terms, own: mine, key, others };
  }
  current.doc = doc;
  return current.terms;
}

/** The definitions a note writes or uses, each once, in the order it does. `uses` is what usesOf gives. */
export function definitionsOnPage(doc, uses) {
  const terms = termsOf(doc), places = terms.definitions.filter((d) => d.path == context.path).map((d) => [d.line, d]);
  for (const [line, { ids }] of uses) for (const id of ids) places.push([line, terms.get(id)[0]]);
  return [...new Set(places.sort((a, b) => a[0] - b[0]).map(([, d]) => d))];
}

/** Where the note uses them, by line number (see usesIn). */
export function usesOf(doc, isLink) {
  const terms = termsOf(doc), old = uses.get(doc);
  if (old && old.terms == terms && old.index == context.index) return old.found;
  const found = usesIn(doc.iterLines(), terms, current.own, isLink);
  uses.set(doc, { terms, index: context.index, found });
  return found;
}
