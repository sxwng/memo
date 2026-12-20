// Messages to the Mac app. Outside the app (a plain browser) they are logged instead.
const handler = window.webkit?.messageHandlers?.memo;
export function send(type, data = {}) {
  if (handler) handler.postMessage({ type, ...data });
  else (window.memoLog ||= []).push({ type, ...data });
}
