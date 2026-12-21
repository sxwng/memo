// What the app tells the editor about the note's surroundings: its folder, every note's path for links, the tags in use, and what is defined in other notes.
import { StateEffect } from "@codemirror/state";
import { makeIndex } from "./links.js";

export const context = { folder: "", path: "", index: makeIndex([]), tags: [], definitions: [] };
let known = null;
/** Returns false when nothing changed, so an unchanged list never redraws a table being edited. */
export function setNotes(notes) {
  const key = notes.join("\n");
  if (key == known) return false;
  known = key;
  context.index = makeIndex(notes);
  return true;
}

/** Sent when something outside the text (links, results) changed and the page must be redrawn. */
export const redraw = StateEffect.define();
