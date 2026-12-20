// Messages to the Mac app. Outside the app (a plain browser) they are logged instead.
const handler = globalThis.webkit?.messageHandlers?.memo;
export function send(type, data = {}) {
  if (handler) handler.postMessage({ type, ...data });
  else (globalThis.memoLog ||= []).push({ type, ...data });
}
