// What graphs, diagrams, tables and results have in common: making elements, buttons, and handling the mouse.

export function make(parent, tag, className, text) {
  const el = parent.appendChild(document.createElement(tag));
  if (className) el.className = className;
  if (text != null) el.textContent = text;
  return el;
}

/** A button that leaves the keyboard where it is. */
export function tool(parent, label, title, action, className = "") {
  const b = make(parent, "button", className, label);
  b.type = "button";
  if (title) b.title = title;
  b.addEventListener("mousedown", (e) => e.preventDefault());
  b.addEventListener("click", action);
  return b;
}

/** Lets a block's bottom edge be dragged. */
export function dragHeight(grip, read, change) {
  grip.addEventListener("pointerdown", (e) => {
    e.preventDefault();
    grip.setPointerCapture(e.pointerId);
    const start = e.clientY, height = read();
    const at = (m) => Math.round(Math.max(160, Math.min(900, height + m.clientY - start)));
    const move = (m) => change(at(m), false);
    const up = (m) => { grip.removeEventListener("pointermove", move); grip.removeEventListener("pointerup", up); if (at(m) != height) change(at(m), true); };
    grip.addEventListener("pointermove", move);
    grip.addEventListener("pointerup", up);
  });
}

/** Pinching zooms, and so does ⌘ with scrolling; plain scrolling moves the note. `zoom` gets how many times larger, and where. */
export function pinchToZoom(el, zoom) {
  const at = (by, e) => { const box = el.getBoundingClientRect(); zoom(by, e.clientX - box.left, e.clientY - box.top); };
  el.addEventListener("wheel", (e) => {
    if (!e.ctrlKey && !e.metaKey) return;
    e.preventDefault();
    at(Math.exp(Math.max(-60, Math.min(60, -e.deltaY)) * 0.006), e);
  }, { passive: false });
  let last = 1;
  el.addEventListener("gesturestart", (e) => { e.preventDefault(); last = 1; });
  el.addEventListener("gesturechange", (e) => { e.preventDefault(); at(e.scale / last, e); last = e.scale; });
}
