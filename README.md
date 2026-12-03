# 🍼 青云宗 AI 修仙桌宠 (QingyunZong AI Desktop Pet)

**零入侵、跨平台（macOS + Windows）、支持国内外全部 AI 大模型的 3D 盲盒/丑萌修仙桌面宠物。**

不管你用的是 **Antigravity、Claude Code、Codex、Cursor、Trae、Cline**，还是网页版的 **DeepSeek、豆包、Kimi、通义千问、智谱清言、腾讯元宝、文心一言、ChatGPT、Claude、Gemini**——AI 干活时半空浮起 3D 小丹炉，任务一完成，金光横跨屏幕飞进大丹炉炸出 **「✨ 丹成了！」**，出错就焦黑甩锅 **「💥 炸炉了！」**。

![青云宗 3D 盲盒桌宠预览](docs/preview_demo.png)

---

## ✨ 核心特性

- **🎭 6 个 3D 手脚全动萌娃 + 每人 3 套衣服（共 18 种造型）**：
  - 1 号痞萌魔童 / 2 号毛绒胖团子 / 3 号软陶粘土丑萌娃 / 4 号三岁半白金小老祖 / 18 号小龅牙贪吃师弟 / 20 号鸡窝头炸炉狂
  - 每个角色自带 **5 帧手脚独立动作**（站立、迈左脚摆手、迈右脚摆手、举双手欢呼、坐地晃脚），右键或菜单栏随时切换左娃、右娃和 3 套法袍。
- **🕊️ 全屏独立自由拖拽 + 99% 透明鼠标穿透**：
  - **大丹炉、小丹炉、左娃、右娃 4 个物体全部各自独立**，可拖到屏幕任意角落永久记住位置，空白区域完全鼠标穿透，零干扰写代码。
  - 小丹炉放得越远，任务完成时**金色流光划出的跨屏飞丹抛物线越帅**；平时无任务自动隐藏。
- **🎬 10 套修仙短剧动作定时自动轮换 + 纯鼠标专属互动**：
  - 无需输入任何命令，定时自动演：⚡渡劫劈雷、🧧撒黄符、🍼坐地喝灵奶、👑三岁半掌门放狠话、🍲偷涮火锅、💨变大白萝卜、🐉骑迷你胖小龙巡逻、🪞照铜镜臭美、🚩举小红旗打 call、☔撑油纸伞挡雷、⚔️3D 御剑兜风、🥁敲木鱼（功德+1/Bug-1）。
  - 鼠标专属交互：单击摸头吃醋、双击面对面贴贴/传金丹/猜拳/过招、左右连点追跑、拎起放头顶叠罗汉、骑龙/御剑时点击空中 360° 翻跟头、炸炉点任意娃互相拍灰和好。
- **🌐 国内外全模型 & 全工具通用**：
  - **免配置自动联动**：Antigravity、Claude Code（含接入 DeepSeek / Kimi / GLM / Qwen / MiniMax）、Codex CLI、VS Code / Cursor / Trae（Cline & Roo Code）。
  - **全网页大模型联动**：装上自带的 `browser-extension` 浏览器插件，即刻自动支持 DeepSeek、豆包、Kimi、通义千问、智谱清言、腾讯元宝、文心一言、ChatGPT、Claude、Gemini、Grok、Perplexity。
  - **极简开放本地接口**：任何脚本/工具向 `http://127.0.0.1:27182` 发一条 HTTP 请求即可触发开炉/成丹/炸炉。
- **🪶 极致轻量**：macOS 原生 Swift + WKWebView 仅 **~2.5 MB**（内存 ~45 MB）；Windows 原生 .NET 8 + WebView2 同样免 Electron 臃肿体积。

---

## 🚀 安装与使用

### 1. macOS（支持 Apple Silicon M1~M4 与 Intel 芯片）
1. 前往 [Releases](../../releases) 下载 `QingyunPet-macOS-Universal.zip` 并解压得到 **`青云宗AI修仙桌宠.app`**。
2. 首次打开如遇系统提示「无法验证开发者」：右键 App → 点 **「打开」**（或在终端执行 `xattr -cr ~/Downloads/青云宗AI修仙桌宠.app`）。
3. 启动后在顶部菜单栏会出现 **`🍼青云宗`**，右键萌娃或点菜单栏即可换角色、换衣服、调大小或体验摆位模式。

**从源码本地构建 macOS 版（无需安装任何第三方依赖）：**
```bash
python3 macos/build_macos.py --arch universal --out "dist/青云宗AI修仙桌宠.app"
```

### 2. Windows 10 / 11（64 位）
1. 前往 [Releases](../../releases) 下载 `QingyunPet-Windows-x64.zip` 解压后运行 `QingyunPet.exe`。
2. 需系统已安装 [.NET 8 Desktop Runtime](https://dotnet.microsoft.com/download/dotnet/8.0)（Win11 自带 WebView2）。
3. 运行后右键右下角系统托盘图标或直接右键萌娃即可切换角色、换装与演示。

**从源码构建 Windows 版：**
```powershell
python macos/build_macos.py --html-only windows/pet_main.html
dotnet publish windows/QingyunPet.csproj -c Release -r win-x64 --self-contained false -o dist/QingyunPet-Windows-x64
```

### 3. 联动网页版大模型（DeepSeek / 豆包 / Kimi / 千问 / ChatGPT 等）
1. 下载解压 `QingyunPet-Browser-Extension.zip`（或直接使用本仓库 `browser-extension/` 目录）。
2. 在 Chrome / Edge 地址栏打开 `chrome://extensions/` → 开启右上角 **「开发者模式」** → 点击 **「加载已解压的扩展程序」** → 选择 `browser-extension` 文件夹即可。
3. 保持青云宗桌宠运行，在任意网页 AI 对话时即自动开炉、答完自动跨屏飞金丹！

---

## 🔌 开发者通用本地接口（接入任意国内/自建模型）

桌宠启动后会在本机仅限回环地址监听 `http://127.0.0.1:27182`：

```bash
# 1. 开始任务（亮起小丹炉）
curl -X POST http://127.0.0.1:27182/event \
  -H "Content-Type: application/json" \
  -d '{"type":"start","id":"job1","title":"DeepSeek 推理中"}'

# 2. 任务完成（金光跨屏飞入大丹炉 → ✨丹成了！）
curl -X POST http://127.0.0.1:27182/event \
  -H "Content-Type: application/json" \
  -d '{"type":"done","id":"job1"}'

# 3. 任务报错（💥炸炉甩锅）
curl -X POST http://127.0.0.1:27182/event \
  -H "Content-Type: application/json" \
  -d '{"type":"error","id":"job1"}'
```

---

## 📁 目录结构

```text
qingyun-pet/
├── core/pet_stage.html          # macOS & Windows 共享的 60fps 3D 萌娃动画与交互内核
├── assets/                      # 6 角色 × 5 帧手脚动作图 + 7 款 3D 道具（共 37 张透明素材）
├── macos/                       # macOS 原生 Swift 宿主（Universal arm64 + x86_64）
├── windows/                     # Windows 原生 C# (.NET 8 + WebView2) 宿主
├── browser-extension/           # Chrome / Edge 国内外全网页大模型联动扩展 (Manifest V3)
└── .github/workflows/release.yml # 打 tag 自动编译发布 macOS + Windows + 插件三件套
```

## 📄 开源协议

本项目基于 [MIT License](LICENSE) 开源，所有角色与道具均为原创 3D 素材，欢迎 Star、Fork 与二次创作！
