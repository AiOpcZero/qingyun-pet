const BRIDGE_URL = "http://127.0.0.1:27182";

chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  if (!msg || !msg.cmd) return;
  if (msg.cmd === "health") {
    fetch(`${BRIDGE_URL}/health`)
      .then((r) => r.json())
      .then((d) => sendResponse({ ok: true, data: d }))
      .catch(() => sendResponse({ ok: false }));
    return true;
  }
  if (msg.cmd === "event") {
    fetch(`${BRIDGE_URL}/event`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        type: msg.type,
        id: msg.id || "web_ai",
        title: msg.title || "网页大模型",
      }),
    })
      .then(() => sendResponse({ ok: true }))
      .catch(() => sendResponse({ ok: false }));
    return true;
  }
});
