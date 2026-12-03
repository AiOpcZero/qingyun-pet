const st = document.getElementById("st");
chrome.runtime.sendMessage({ cmd: "health" }, (res) => {
  if (res && res.ok) {
    st.innerHTML = '<span class="ok">✅ 已连上本地青云宗桌宠</span>';
  } else {
    st.innerHTML = '<span class="err">⚠️ 未检测到桌宠，请先打开青云宗桌宠 App</span>';
  }
});

document.getElementById("b-start").onclick = () =>
  chrome.runtime.sendMessage({ cmd: "event", type: "start", id: "popup_test", title: "网页测试" });
document.getElementById("b-done").onclick = () =>
  chrome.runtime.sendMessage({ cmd: "event", type: "done", id: "popup_test", title: "网页测试" });
document.getElementById("b-err").onclick = () =>
  chrome.runtime.sendMessage({ cmd: "event", type: "error", id: "popup_test", title: "网页测试" });
