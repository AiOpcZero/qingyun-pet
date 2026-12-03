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
    '.stop-generating',
  ];

  function isVisible(el) {
    if (!el) return false;
    const r = el.getBoundingClientRect();
    return r.width > 4 && r.height > 4 && getComputedStyle(el).visibility !== "hidden" && getComputedStyle(el).opacity !== "0";
  }

  function detectGenerating() {
    for (const sel of STOP_SELECTORS) {
      const el = document.querySelector(sel);
      if (isVisible(el)) return true;
    }
    const btns = document.querySelectorAll('button, [role="button"]');
    for (const b of btns) {
      if (!isVisible(b)) continue;
      const txt = ((b.innerText || "") + " " + (b.getAttribute("aria-label") || "") + " " + (b.getAttribute("title") || "")).trim();
      if (txt.length > 0 && txt.length < 32 && STOP_RE.test(txt)) return true;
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
