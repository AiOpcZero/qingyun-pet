(() => {
  const HOST_NAMES = {
    "chat.deepseek.com": "DeepSeek",
    "www.doubao.com": "豆包",
    "kimi.moonshot.cn": "Kimi",
    "www.kimi.com": "Kimi",
    "kimi.ai": "Kimi",
    "tongyi.aliyun.com": "通义千问",
    "qianwen.aliyun.com": "通义千问",
    "chat.qwen.ai": "通义千问",
    "chatglm.cn": "智谱清言",
    "yuanbao.tencent.com": "腾讯元宝",
    "yiyan.baidu.com": "文心一言",
    "hailuoai.com": "海螺AI",
    "chat.minimaxi.com": "MiniMax",
    "chatgpt.com": "ChatGPT",
    "chat.openai.com": "ChatGPT",
    "claude.ai": "Claude",
    "gemini.google.com": "Gemini",
    "grok.com": "Grok",
    "www.perplexity.ai": "Perplexity",
  };

  const siteName = HOST_NAMES[location.hostname] || location.hostname;
  const tabKey = `web_${location.hostname.replace(/\W+/g, "_")}`;

  const STOP_RE = /(停止生成|停止响应|停止回答|停止输出|中断生成|终止|stop generating|stop response|stop streaming|^stop$)/i;
  const STOP_SELECTORS = [
    'button[data-testid="stop-button"]',
    'button[aria-label*="Stop"]',
    'button[aria-label*="停止"]',
    '[data-testid*="stop"]',
    '[data-testid="chat_input_local_break_button"]',
    '.stop-generating',
    '[class*="stop-btn"]',
    '[class*="stopButton"]',
    '[class*="StopButton"]',
    'button[class*="stop"]',
    '[role="button"][class*="stop"]',
  ];

  // Fallback for sites whose stop button is a pure SVG square icon with no label:
  // also watch whether page text length in main chat container is actively growing!
  let lastMainTextLen = 0;
  let growthTicks = 0;

  function isVisible(el) {
    if (!el) return false;
    const r = el.getBoundingClientRect();
    return r.width > 4 && r.height > 4 && getComputedStyle(el).visibility !== "hidden" && getComputedStyle(el).opacity !== "0";
  }

  function hasSquareStopIcon(btn) {
    const rect = btn.querySelector("svg rect");
    if (!rect) return false;
    const w = parseFloat(rect.getAttribute("width") || "0");
    const h = parseFloat(rect.getAttribute("height") || "0");
    return w >= 6 && h >= 6 && Math.abs(w - h) <= 3;
  }

  function detectGenerating() {
    for (const sel of STOP_SELECTORS) {
      const el = document.querySelector(sel);
      if (isVisible(el)) return true;
    }
    const btns = document.querySelectorAll('button, [role="button"]');
    const vh = window.innerHeight || 800;
    for (const b of btns) {
      if (!isVisible(b)) continue;
      const txt = ((b.innerText || "") + " " + (b.getAttribute("aria-label") || "") + " " + (b.getAttribute("title") || "")).trim();
      if (txt.length > 0 && txt.length < 32 && STOP_RE.test(txt)) return true;
      // Square SVG stop icon inside lower composer region (common in DeepSeek/Doubao/Kimi/Qwen)
      const r = b.getBoundingClientRect();
      if (r.top > vh * 0.55 && r.width <= 54 && r.height <= 54 && txt.length === 0 && hasSquareStopIcon(b)) {
        return true;
      }
    }
    // Streaming text growth fallback (requires 2 consecutive 550ms ticks of text growing inside main area)
    const root = document.querySelector("main") || document.body;
    const curLen = root ? (root.innerText || "").length : 0;
    const grew = lastMainTextLen > 0 && curLen - lastMainTextLen >= 6 && curLen - lastMainTextLen < 4000;
    lastMainTextLen = curLen;
    if (grew) {
      growthTicks = Math.min(4, growthTicks + 1);
      if (growthTicks >= 2) return true;
    } else {
      growthTicks = Math.max(0, growthTicks - 1);
    }
    return false;
  }

  function sendBridge(type) {
    try {
      chrome.runtime.sendMessage({ cmd: "event", type, id: tabKey, title: `${siteName} 炼丹` });
    } catch (_) {}
  }

  let wasGenerating = false;
  let idleStreak = 0;

  setInterval(() => {
    const nowGen = detectGenerating();
    if (nowGen) {
      idleStreak = 0;
      if (!wasGenerating) {
        wasGenerating = true;
        sendBridge("start");
      }
    } else if (wasGenerating) {
      idleStreak++;
      if (idleStreak >= 2) {
        wasGenerating = false;
        idleStreak = 0;
        sendBridge("done");
      }
    }
  }, 550);
})();
