// A stand-in for the editor: real CodeMirror state and Memo's real commands, without a page.
import { EditorState, EditorSelection } from "@codemirror/state";
import { ensureSyntaxTree } from "@codemirror/language";
import { memoMarkdown } from "../src/syntax.js";
import * as command from "../src/commands.js";

/** `text` marks the cursor with "¦", or a selection with two of them. */
export function editor(text) {
  const parts = text.split("¦"), anchor = parts[0].length, head = parts.length > 2 ? anchor + parts[1].length : anchor;
  const view = {
    state: EditorState.create({ doc: parts.join(""), selection: EditorSelection.single(anchor, head), extensions: [memoMarkdown] }),
    dispatch(...specs) { this.state = this.state.update(...specs).state; ensureSyntaxTree(this.state, this.state.doc.length, 1000); },
    focus() {},
  };
  return view;
}
export function shown(view) {
  const { from, to } = view.state.selection.main, text = view.state.doc.toString();
  return from == to ? text.slice(0, from) + "¦" + text.slice(from) : text.slice(0, from) + "¦" + text.slice(from, to) + "¦" + text.slice(to);
}
/** Runs one command on marked text and returns the marked result. */
export function after(run, text, times = 1) {
  const view = editor(text);
  for (let i = 0; i < times; i++) if (!run(view)) return "not handled";
  return shown(view);
}
export const enter = command.smartEnter(() => 4);
export { command };
