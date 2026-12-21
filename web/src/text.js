export const escapeHTML = (s) => s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

/** The smallest change that turns `old` into `next`, as {from, to, insert}, so cursors and results elsewhere stay put. */
export function smallestChange(old, next) {
  let a = 0, b = 0;
  const most = Math.min(old.length, next.length);
  while (a < most && old[a] == next[a]) a++;
  while (b < most - a && old[old.length - 1 - b] == next[next.length - 1 - b]) b++;
  return { from: a, to: old.length - b, insert: next.slice(a, next.length - b) };
}
