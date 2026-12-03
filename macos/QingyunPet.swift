import Cocoa
import WebKit
import SQLite3
import Darwin

// ==================== Full-Screen Transparent Borderless Overlay Window ====================
final class PetOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect) {
        super.init(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.isMovableByWindowBackground = false
        self.ignoresMouseEvents = true
    }
}

final class ClearWebView: WKWebView {
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// ==================== Universal Localhost HTTP Bridge (127.0.0.1:27182) ====================
// Lets Chrome/Edge extension (DeepSeek / Doubao / Kimi / Qwen / ChatGPT / Claude / Gemini)
// and any CLI hook trigger mini cauldron start / golden pill done / boom!
final class LocalHttpBridge {
    private var serverFd: Int32 = -1
    private var running = false
    private let port: UInt16 = 27182
    private let queue = DispatchQueue(label: "qingyun.http.bridge", qos: .utility)

    var onRemoteEvent: ((_ type: String, _ id: String, _ title: String) -> Void)?

    func start() {
        queue.async { [weak self] in
            self?.runServer()
        }
    }

    func stop() {
        running = false
        if serverFd >= 0 {
            close(serverFd)
            serverFd = -1
        }
    }

    private func runServer() {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 16) == 0 else {
            close(fd)
            return
        }
        self.serverFd = fd
        self.running = true

        while running {
            var clientAddr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(fd, $0, &len)
                }
            }
            if cfd < 0 { continue }
            DispatchQueue.global(qos: .utility).async { [weak self] in
                self?.handleClient(cfd)
            }
        }
    }

    private func handleClient(_ cfd: Int32) {
        defer { close(cfd) }
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(cfd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var buf = [UInt8](repeating: 0, count: 8192)
        let n = recv(cfd, &buf, buf.count - 1, 0)
        guard n > 0 else { return }
        let raw = String(bytes: buf[0..<n], encoding: .utf8) ?? ""
        let firstLine = raw.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? ""
        let parts = firstLine.split(separator: " ")
        let method = parts.count > 0 ? String(parts[0]) : "GET"
        let pathFull = parts.count > 1 ? String(parts[1]) : "/"

        let corsHeaders = """
        Access-Control-Allow-Origin: *\r
        Access-Control-Allow-Methods: GET, POST, OPTIONS\r
        Access-Control-Allow-Headers: Content-Type\r
        Access-Control-Allow-Private-Network: true\r
        Content-Type: application/json; charset=utf-8\r
        Connection: close\r
        """

        if method == "OPTIONS" {
            let resp = "HTTP/1.1 204 No Content\r\n\(corsHeaders)\r\n\r\n"
            _ = resp.withCString { send(cfd, $0, strlen($0), 0) }
            return
        }

        let pathOnly = pathFull.split(separator: "?").first.map(String.init) ?? "/"
        var evType = ""
        var evId = "web_task"
        var evTitle = "AI 炼丹任务"

        if pathOnly == "/health" {
            let body = #"{"ok":true,"app":"qingyun-pet","version":"1.0.0","port":27182}"#
            let resp = "HTTP/1.1 200 OK\r\n\(corsHeaders)\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
            _ = resp.withCString { send(cfd, $0, strlen($0), 0) }
            return
        }

        // Parse query string if present
        if let qIdx = pathFull.firstIndex(of: "?") {
            let qStr = String(pathFull[pathFull.index(after: qIdx)...])
            for kv in qStr.split(separator: "&") {
                let p = kv.split(separator: "=", maxSplits: 1)
                if p.count == 2 {
                    let k = String(p[0])
                    let v = String(p[1]).removingPercentEncoding ?? String(p[1])
                    if k == "id" && !v.isEmpty { evId = v }
                    else if k == "title" && !v.isEmpty { evTitle = v }
                    else if k == "type" && !v.isEmpty { evType = v }
                }
            }
        }

        if pathOnly == "/start" { evType = "start" }
        else if pathOnly == "/done" || pathOnly == "/pill" { evType = "done" }
        else if pathOnly == "/error" || pathOnly == "/boom" { evType = "error" }

        // Parse JSON body for POST /event
        if let bodyRange = raw.range(of: "\r\n\r\n") {
            let bodyStr = String(raw[bodyRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let bd = bodyStr.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: bd) as? [String: Any] {
                if let t = obj["type"] as? String, !t.isEmpty { evType = t }
                if let i = obj["id"] as? String, !i.isEmpty { evId = i }
                if let ti = obj["title"] as? String, !ti.isEmpty { evTitle = ti }
            }
        }

        if !evType.isEmpty {
            onRemoteEvent?(evType, evId, evTitle)
        }

        let body = #"{"ok":true}"#
        let resp = "HTTP/1.1 200 OK\r\n\(corsHeaders)\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        _ = resp.withCString { send(cfd, $0, strlen($0), 0) }
    }
}

// ==================== Universal All-Model Monitor (AGY + Claude Code + Codex + Cline/Roo/Trae + HTTP) ====================
final class UniversalAiMonitor {
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let agyBrainDir: URL
    private let agyDbPath: String
    private let claudeDir: URL
    private let codexDir: URL
    private let ideTaskDirs: [URL]

    private var fileOffsets: [String: UInt64] = [:]
    private var ideFileSizes: [String: (size: UInt64, lastGrow: TimeInterval, active: Bool)] = [:]
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "qingyun.universal.monitor", qos: .utility)

    var pillsCount: Int = 0
    var boomsCount: Int = 0
    private var statsDayKey: String = ""
    private var convTitles: [String: String] = [:]
    private var activeTasksMap: [String: (title: String, lastActive: TimeInterval, timeout: TimeInterval)] = [:]
    private var prevAgyRunning: Set<String> = []

    var onEvent: (([String: Any]) -> Void)?
    var onStats: (([String: Any]) -> Void)?
    var onTasks: (([[String: Any]]) -> Void)?

    private static func todayKey() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: Date())
    }

    private func loadDailyStats() {
        let day = UniversalAiMonitor.todayKey()
        statsDayKey = day
        if UserDefaults.standard.string(forKey: "v5_statsDay") == day {
            pillsCount = UserDefaults.standard.integer(forKey: "v5_pillsCount")
            boomsCount = UserDefaults.standard.integer(forKey: "v5_boomsCount")
        } else {
            pillsCount = 0; boomsCount = 0
            UserDefaults.standard.set(day, forKey: "v5_statsDay")
            UserDefaults.standard.set(0, forKey: "v5_pillsCount")
            UserDefaults.standard.set(0, forKey: "v5_boomsCount")
        }
    }

    private func saveDailyStats() {
        let day = UniversalAiMonitor.todayKey()
        if day != statsDayKey {
            statsDayKey = day
            pillsCount = 0; boomsCount = 0
        }
        UserDefaults.standard.set(day, forKey: "v5_statsDay")
        UserDefaults.standard.set(pillsCount, forKey: "v5_pillsCount")
        UserDefaults.standard.set(boomsCount, forKey: "v5_boomsCount")
    }

    init() {
        agyBrainDir = home.appendingPathComponent(".gemini/antigravity/brain")
        agyDbPath = home.appendingPathComponent(".gemini/antigravity/conversation_summaries.db").path
        claudeDir = home.appendingPathComponent(".claude/projects")
        codexDir = home.appendingPathComponent(".codex/sessions")
        let appSup = home.appendingPathComponent("Library/Application Support")
        ideTaskDirs = [
            appSup.appendingPathComponent("Code/User/globalStorage/saoudrizwan.claude-dev/tasks"),
            appSup.appendingPathComponent("Code/User/globalStorage/rooveterinaryinc.roo-cline/tasks"),
            appSup.appendingPathComponent("Cursor/User/globalStorage/saoudrizwan.claude-dev/tasks"),
            appSup.appendingPathComponent("Cursor/User/globalStorage/rooveterinaryinc.roo-cline/tasks"),
            appSup.appendingPathComponent("Trae/User/globalStorage/saoudrizwan.claude-dev/tasks"),
        ]
        loadDailyStats()
    }

    func start() {
        queue.async { [weak self] in
            self?.bootstrap()
            self?.startPolling()
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    // External HTTP trigger (from Chrome/Edge browser extension or CLI hook!)
    func injectExternalEvent(type: String, id: String, title: String) {
        queue.async { [weak self] in
            guard let self = self else { return }
            let now = Date().timeIntervalSince1970
            let key = "ext_\(id)"
            if type == "start" || type == "cook" || type == "tool" {
                self.activeTasksMap[key] = (title, now, 180)
                self.emitEvent(["type": "tool", "convId": key, "kind": "cook", "title": title])
                self.publishTasks()
            } else if type == "done" || type == "pill" || type == "finish" {
                self.activeTasksMap.removeValue(forKey: key)
                self.pillsCount += 1
                self.emitEvent(["type": "pill", "convId": key, "title": title])
                self.emitStats()
                self.publishTasks()
            } else if type == "error" || type == "boom" {
                self.activeTasksMap.removeValue(forKey: key)
                self.boomsCount += 1
                self.emitEvent(["type": "boom", "convId": key, "title": title])
                self.emitStats()
                self.publishTasks()
            }
        }
    }

    private func loadAgyRunningFromDb() -> Set<String> {
        var runningIds = Set<String>()
        var db: OpaquePointer?
        guard sqlite3_open_v2(agyDbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return runningIds }
        defer { sqlite3_close(db) }

        let sql = "SELECT conversation_id, title, preview, status FROM conversation_summaries WHERE nesting_depth = 0 ORDER BY last_modified_time DESC LIMIT 60"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let cid = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
                let title = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                let preview = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
                let status = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? ""
                let best = !title.isEmpty ? title : preview
                if !cid.isEmpty && !best.isEmpty { convTitles[cid] = String(best.prefix(18)) }
                if status == "CASCADE_RUN_STATUS_RUNNING" && !cid.isEmpty { runningIds.insert(cid) }
            }
        }
        sqlite3_finalize(stmt)
        return runningIds
    }

    private func recentFiles(in root: URL, suffix: String, maxDepth: Int = 3, maxAgeSec: TimeInterval = 86400) -> [URL] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let cutoff = Date().timeIntervalSince1970 - maxAgeSec
        var results: [URL] = []
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
            options: [.skipsPackageDescendants]
        ) else { return [] }

        for case let url as URL in enumerator {
            let depth = url.pathComponents.count - root.pathComponents.count
            if depth > maxDepth { enumerator.skipDescendants(); continue }
            guard url.path.hasSuffix(suffix) else { continue }
            if let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
               vals.isRegularFile == true,
               let mdate = vals.contentModificationDate,
               mdate.timeIntervalSince1970 >= cutoff {
                results.append(url)
            }
        }
        return results
    }

    private func agyTranscriptUrls() -> [URL] {
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: agyBrainDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        return dirs.compactMap {
            let u = $0.appendingPathComponent(".system_generated/logs/transcript.jsonl")
            return FileManager.default.fileExists(atPath: u.path) ? u : nil
        }
    }

    private func bootstrap() {
        prevAgyRunning = loadAgyRunningFromDb()
        for u in agyTranscriptUrls() {
            if let sz = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? UInt64 {
                fileOffsets[u.path] = sz
            }
        }
        for u in recentFiles(in: claudeDir, suffix: ".jsonl", maxDepth: 2) {
            if let sz = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? UInt64 {
                fileOffsets[u.path] = sz
            }
        }
        for u in recentFiles(in: codexDir, suffix: ".jsonl", maxDepth: 4) {
            if let sz = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? UInt64 {
                fileOffsets[u.path] = sz
            }
        }
        for dir in ideTaskDirs {
            for u in recentFiles(in: dir, suffix: "api_conversation_history.json", maxDepth: 2) {
                if let sz = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? UInt64 {
                    ideFileSizes[u.path] = (sz, 0, false)
                }
            }
        }
        emitStats()
        publishTasks()
    }

    private func startPolling() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.5, repeating: 0.5)
        var tick = 0
        t.setEventHandler { [weak self] in
            guard let self = self else { return }
            tick += 1
            self.pollAgyLogs()
            self.pollClaudeLogs()
            if tick % 2 == 0 {
                self.pollCodexLogs()
                self.pollIdeTasks()
                self.syncAgyDbAndPublish()
            }
        }
        t.resume()
        self.timer = t
    }

    private func readNewLines(url: URL) -> [String] {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fsize = attrs[.size] as? UInt64 else { return [] }
        var prev = fileOffsets[url.path] ?? fsize
        if fsize < prev { prev = 0 }
        if fsize <= prev { return [] }
        guard let fh = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? fh.close() }
        try? fh.seek(toOffset: prev)
        let data = fh.readDataToEndOfFile()
        fileOffsets[url.path] = fsize
        guard let str = String(data: data, encoding: .utf8) else { return [] }
        return str.split(separator: "\n").map(String.init)
    }

    // 1. Antigravity Logs
    private func pollAgyLogs() {
        let now = Date().timeIntervalSince1970
        for url in agyTranscriptUrls() {
            let lines = readNewLines(url: url)
            if lines.isEmpty { continue }
            let cid = url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
            let title = convTitles[cid] ?? "AGY 炼丹"
            for ln in lines {
                guard let d = ln.data(using: .utf8),
                      let rec = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                let rt = rec["type"] as? String ?? ""
                if rt == "USER_INPUT" {
                    activeTasksMap[cid] = (title, now, 50)
                    emitEvent(["type": "decree", "convId": cid, "title": title])
                } else if rt == "PLANNER_RESPONSE" {
                    let tcs = (rec["tool_calls"] as? [[String: Any]]) ?? []
                    if !tcs.isEmpty {
                        let fn = (tcs.first?["name"] as? String) ?? ""
                        let kind = ["write_file", "edit_file"].contains(fn) ? "woodfish"
                            : ["read_file", "grep_search", "search_web"].contains(fn) ? "read" : "cook"
                        activeTasksMap[cid] = (title, now, 50)
                        emitEvent(["type": "tool", "convId": cid, "kind": kind, "title": title])
                    } else if let c = rec["content"] as? String, !c.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        pillsCount += 1
                        activeTasksMap.removeValue(forKey: cid)
                        prevAgyRunning.remove(cid)
                        emitEvent(["type": "pill", "convId": cid, "title": title])
                        emitStats()
                    }
                } else if rt == "GENERIC" {
                    let st = rec["status"] as? String ?? ""
                    let err = rec["error"] as? String ?? ""
                    let content = rec["content"] as? String ?? ""
                    if st == "ERROR" || !err.isEmpty || (content.contains("Command exited with code ") && !content.contains("Command exited with code 0")) {
                        boomsCount += 1
                        activeTasksMap.removeValue(forKey: cid)
                        emitEvent(["type": "boom", "convId": cid, "title": title])
                        emitStats()
                    }
                }
            }
            publishTasks()
        }
    }

    // 2. Claude Code Logs (supports Claude + DeepSeek / Kimi / GLM / Qwen / MiniMax via Claude Code!)
    private func pollClaudeLogs() {
        let now = Date().timeIntervalSince1970
        for url in recentFiles(in: claudeDir, suffix: ".jsonl", maxDepth: 2, maxAgeSec: 3600) {
            let lines = readNewLines(url: url)
            if lines.isEmpty { continue }
            let cid = "cc_" + url.deletingPathExtension().lastPathComponent
            let title = "ClaudeCode 炼丹"
            for ln in lines {
                guard let d = ln.data(using: .utf8),
                      let rec = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                let rt = rec["type"] as? String ?? ""
                if rt == "user" {
                    activeTasksMap[cid] = (title, now, 60)
                    emitEvent(["type": "decree", "convId": cid, "title": title])
                } else if rt == "assistant" {
                    if let msg = rec["message"] as? [String: Any] {
                        let stopReason = msg["stop_reason"] as? String ?? ""
                        if stopReason == "tool_use" {
                            activeTasksMap[cid] = (title, now, 60)
                            emitEvent(["type": "tool", "convId": cid, "kind": "woodfish", "title": title])
                        } else if stopReason == "end_turn" {
                            pillsCount += 1
                            activeTasksMap.removeValue(forKey: cid)
                            emitEvent(["type": "pill", "convId": cid, "title": title])
                            emitStats()
                        }
                    }
                }
            }
            publishTasks()
        }
    }

    // 3. OpenAI Codex CLI Logs
    private func pollCodexLogs() {
        let now = Date().timeIntervalSince1970
        for url in recentFiles(in: codexDir, suffix: ".jsonl", maxDepth: 4, maxAgeSec: 3600) {
            let lines = readNewLines(url: url)
            if lines.isEmpty { continue }
            let cid = "cx_" + url.deletingPathExtension().lastPathComponent
            let title = "Codex 炼丹"
            for ln in lines {
                guard let d = ln.data(using: .utf8),
                      let rec = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                let rt = rec["type"] as? String ?? ""
                if rt == "response_item", let payload = rec["payload"] as? [String: Any] {
                    let role = payload["role"] as? String ?? ""
                    let ptype = payload["type"] as? String ?? ""
                    if role == "user" || ptype == "function_call" {
                        activeTasksMap[cid] = (title, now, 60)
                        emitEvent(["type": "tool", "convId": cid, "kind": "cook", "title": title])
                    } else if role == "assistant" && ptype == "message" {
                        pillsCount += 1
                        activeTasksMap.removeValue(forKey: cid)
                        emitEvent(["type": "pill", "convId": cid, "title": title])
                        emitStats()
                    }
                }
            }
            publishTasks()
        }
    }

    // 4. Cline / Roo Code / Cursor / Trae Task History Growth Watcher
    private func pollIdeTasks() {
        let now = Date().timeIntervalSince1970
        for dir in ideTaskDirs {
            for url in recentFiles(in: dir, suffix: "api_conversation_history.json", maxDepth: 2, maxAgeSec: 1800) {
                guard let sz = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? UInt64 else { continue }
                let key = "ide_" + url.deletingLastPathComponent().lastPathComponent
                let prev = ideFileSizes[url.path] ?? (sz, 0, false)
                if sz > prev.size {
                    ideFileSizes[url.path] = (sz, now, true)
                    activeTasksMap[key] = ("IDE 炼丹", now, 45)
                    emitEvent(["type": "tool", "convId": key, "kind": "cook", "title": "IDE 炼丹"])
                    publishTasks()
                } else if prev.active && now - prev.lastGrow > 4.0 {
                    ideFileSizes[url.path] = (sz, prev.lastGrow, false)
                    activeTasksMap.removeValue(forKey: key)
                    pillsCount += 1
                    emitEvent(["type": "pill", "convId": key, "title": "IDE 炼丹"])
                    emitStats()
                    publishTasks()
                }
            }
        }
    }

    private func syncAgyDbAndPublish() {
        let now = Date().timeIntervalSince1970
        let dbRunning = loadAgyRunningFromDb()
        let finished = prevAgyRunning.subtracting(dbRunning)
        for cid in finished {
            if activeTasksMap[cid] != nil {
                let t = convTitles[cid] ?? "炼丹任务"
                activeTasksMap.removeValue(forKey: cid)
                pillsCount += 1
                emitEvent(["type": "pill", "convId": cid, "title": t])
                emitStats()
            }
        }
        prevAgyRunning = dbRunning
        for cid in dbRunning {
            let t = convTitles[cid] ?? "AGY 炼丹"
            activeTasksMap[cid] = (t, now, 50)
        }
        activeTasksMap = activeTasksMap.filter { now - $0.value.lastActive < $0.value.timeout }
        publishTasks()
    }

    private func publishTasks() {
        let list: [[String: Any]] = activeTasksMap.prefix(4).map { (k, v) in
            ["id": k, "title": v.title]
        }
        DispatchQueue.main.async { [weak self] in
            self?.onTasks?(list)
        }
    }

    func emitStats() {
        saveDailyStats()
        let p = self.pillsCount, b = self.boomsCount
        DispatchQueue.main.async { [weak self] in
            self?.onStats?(["pills": p, "booms": b])
        }
    }

    private func emitEvent(_ ev: [String: Any]) {
        DispatchQueue.main.async { [weak self] in
            self?.onEvent?(ev)
        }
    }
}

// ==================== Main App Delegate ====================
final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler {
    private var statusItem: NSStatusItem!
    private var mainWin: PetOverlayWindow!
    private var mainWeb: ClearWebView!

    private let monitor = UniversalAiMonitor()
    private let httpBridge = LocalHttpBridge()
    private var isHiddenAll = false
    private var isClickThroughLocked = false
    private var roamOn = true
    private var chaseCursorOn = false
    private var soundOn = false
    private var scaleMode = "large"
    private var paceMode = "focus"

    private var leftChar = "c1_motong"
    private var rightChar = "c2_maorong"
    private var leftOutfit = 0
    private var rightOutfit = 0

    private var hitBoxes: [CGRect] = []
    private var mouseTrackerTimer: Timer?
    private var screenWatchTimer: Timer?
    private var lastScreenFrame: NSRect = .zero
    private var lastPushedCursor: CGPoint = .zero
    private var cursorPushTick: Int = 0
    private var launchAtLoginOn = false

    private var miPillBoom = NSMenuItem(title: "✨ 成丹 0 炉  |  💥 炸炉 0 次", action: nil, keyEquivalent: "")
    private var leftCharItems: [String: NSMenuItem] = [:]
    private var rightCharItems: [String: NSMenuItem] = [:]
    private var leftOutfitItems: [Int: NSMenuItem] = [:]
    private var rightOutfitItems: [Int: NSMenuItem] = [:]
    private var scaleItems: [String: NSMenuItem] = [:]
    private var paceItems: [String: NSMenuItem] = [:]
    private var miRoam: NSMenuItem!
    private var miChase: NSMenuItem!
    private var miLock: NSMenuItem!
    private var miSound: NSMenuItem!
    private var miAutoStart: NSMenuItem!
    private var miHide: NSMenuItem!

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.qingyunzong.pet.plist")
    }

    static let charCatalog: [(String, String)] = [
        ("c1_motong",  "1号 · 痞萌魔童（坏笑小虎牙）"),
        ("c2_maorong", "2号 · 毛绒胖团子（白狐领抱奶瓶）"),
        ("c3_niantu",  "3号 · 软陶粘土丑萌娃（抱木鱼）"),
        ("c4_laozu",   "4号 · 三岁半白金小老祖（背巨剑）"),
        ("c18_baoya",  "18号 · 小龅牙贪吃仓鼠师弟（啃鸡腿）"),
        ("c20_jiwo",   "20号 · 鸡窝头翻白眼炸炉狂（举破勺）"),
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard: prevent duplicate overlapping pets when double-clicked twice!
        let myPid = ProcessInfo.processInfo.processIdentifier
        let myBid = Bundle.main.bundleIdentifier
        let others = NSWorkspace.shared.runningApplications.filter { app in
            if app.processIdentifier == myPid { return false }
            if let bid = myBid, app.bundleIdentifier == bid { return true }
            return app.executableURL?.lastPathComponent == "QingyunPet"
        }
        if !others.isEmpty {
            NSApp.terminate(nil)
            return
        }

        NSApp.setActivationPolicy(.accessory)

        leftChar = UserDefaults.standard.string(forKey: "v4_leftChar") ?? "c1_motong"
        rightChar = UserDefaults.standard.string(forKey: "v4_rightChar") ?? "c2_maorong"
        leftOutfit = UserDefaults.standard.integer(forKey: "v4_leftOutfit")
        rightOutfit = UserDefaults.standard.integer(forKey: "v4_rightOutfit")
        scaleMode = UserDefaults.standard.string(forKey: "v5_scaleMode") ?? "large"
        paceMode = UserDefaults.standard.string(forKey: "v5_paceMode") ?? "focus"
        if UserDefaults.standard.object(forKey: "v5_roamOn") != nil {
            roamOn = UserDefaults.standard.bool(forKey: "v5_roamOn")
        }
        chaseCursorOn = UserDefaults.standard.bool(forKey: "v5_chaseOn")
        soundOn = UserDefaults.standard.bool(forKey: "v5_soundOn")
        isClickThroughLocked = UserDefaults.standard.bool(forKey: "v5_lockOn")
        launchAtLoginOn = FileManager.default.fileExists(atPath: launchAgentURL.path)

        setupFullScreenWindow()
        setupStatusBar()
        setupSmartHitTestTimer()

        monitor.onEvent = { [weak self] ev in
            self?.sendToMainJS("window.PetEngine && window.PetEngine.onAgyEvent", payload: ev)
        }
        monitor.onStats = { [weak self] st in
            self?.updateStatusBarStats(st)
        }
        monitor.onTasks = { [weak self] tasks in
            self?.sendToMainJS("window.PetEngine && window.PetEngine.onTasks", payload: ["tasks": tasks])
        }
        monitor.start()

        httpBridge.onRemoteEvent = { [weak self] type, id, title in
            self?.monitor.injectExternalEvent(type: type, id: id, title: title)
        }
        httpBridge.start()
    }

    private func resourceURL(_ name: String) -> URL {
        if let u = Bundle.main.url(forResource: name, withExtension: "html") { return u }
        let dir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        return dir.appendingPathComponent("\(name).html")
    }

    private func setupFullScreenWindow() {
        let sf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 875)
        lastScreenFrame = sf

        mainWin = PetOverlayWindow(frame: sf)
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(self, name: "petHost")
        mainWeb = ClearWebView(frame: NSRect(origin: .zero, size: sf.size), configuration: cfg)
        mainWeb.setValue(false, forKey: "drawsBackground")
        mainWeb.autoresizingMask = [.width, .height]
        mainWin.contentView = mainWeb

        let mainHtml = resourceURL("pet_main")
        mainWeb.loadFileURL(mainHtml, allowingReadAccessTo: mainHtml.deletingLastPathComponent())
        mainWin.orderFrontRegardless()

        screenWatchTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            guard let self = self, let cur = NSScreen.main?.visibleFrame else { return }
            if abs(cur.width - self.lastScreenFrame.width) > 2 || abs(cur.height - self.lastScreenFrame.height) > 2 {
                self.lastScreenFrame = cur
                self.mainWin.setFrame(cur, display: true)
                self.sendToMainJS("window.PetEngine && window.PetEngine.onResize", payload: [
                    "w": Int(cur.width), "h": Int(cur.height)
                ])
            }
        }
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "🍼青云宗"

        let menu = NSMenu()
        miPillBoom.isEnabled = false
        menu.addItem(miPillBoom)
        let miPort = NSMenuItem(title: "🌐 全模型通用桥：已就绪（支持全端 + 网页插件）", action: nil, keyEquivalent: "")
        miPort.isEnabled = false
        menu.addItem(miPort)
        menu.addItem(NSMenuItem.separator())

        menu.addItem(NSMenuItem(title: "✨ 演示：小丹炉炼丹 → 金光飞入大丹炉", action: #selector(demoFlyingPill), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "📌 摆位模式：临时显示小丹炉（全屏自由拖）", action: #selector(pinMiniForPlacement), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "🎲 随机换一组新搭档（6 娃任搭）", action: #selector(randomPair), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())

        let lMenu = NSMenu()
        for (k, label) in AppDelegate.charCatalog {
            let it = NSMenuItem(title: label, action: #selector(pickLeftChar(_:)), keyEquivalent: "")
            it.representedObject = k; it.state = (k == leftChar) ? .on : .off
            lMenu.addItem(it); leftCharItems[k] = it
        }
        let lParent = NSMenuItem(title: "👈 换左边角色（6 选 1）", action: nil, keyEquivalent: "")
        lParent.submenu = lMenu; menu.addItem(lParent)

        let rMenu = NSMenu()
        for (k, label) in AppDelegate.charCatalog {
            let it = NSMenuItem(title: label, action: #selector(pickRightChar(_:)), keyEquivalent: "")
            it.representedObject = k; it.state = (k == rightChar) ? .on : .off
            rMenu.addItem(it); rightCharItems[k] = it
        }
        let rParent = NSMenuItem(title: "👉 换右边角色（6 选 1）", action: nil, keyEquivalent: "")
        rParent.submenu = rMenu; menu.addItem(rParent)

        let loMenu = NSMenu()
        for (idx, lbl) in [(0, "① 经典原版法袍"), (1, "② 仙门限定异色袍"), (2, "③ 暗夜/鎏金尊享袍")] {
            let it = NSMenuItem(title: lbl, action: #selector(pickLeftOutfit(_:)), keyEquivalent: "")
            it.tag = idx; it.state = (idx == leftOutfit) ? .on : .off
            loMenu.addItem(it); leftOutfitItems[idx] = it
        }
        let loParent = NSMenuItem(title: "👘 左娃换衣服（3 套）", action: nil, keyEquivalent: "")
        loParent.submenu = loMenu; menu.addItem(loParent)

        let roMenu = NSMenu()
        for (idx, lbl) in [(0, "① 经典原版法袍"), (1, "② 仙门限定异色袍"), (2, "③ 暗夜/鎏金尊享袍")] {
            let it = NSMenuItem(title: lbl, action: #selector(pickRightOutfit(_:)), keyEquivalent: "")
            it.tag = idx; it.state = (idx == rightOutfit) ? .on : .off
            roMenu.addItem(it); rightOutfitItems[idx] = it
        }
        let roParent = NSMenuItem(title: "👗 右娃换衣服（3 套）", action: nil, keyEquivalent: "")
        roParent.submenu = roMenu; menu.addItem(roParent)

        let scMenu = NSMenu()
        for (k, lbl) in [("large", "🖐 大号清晰（默认）"), ("medium", "👌 标准体型"), ("small", "🤏 精致小巧")] {
            let it = NSMenuItem(title: lbl, action: #selector(pickScale(_:)), keyEquivalent: "")
            it.representedObject = k; it.state = (k == scaleMode) ? .on : .off
            scMenu.addItem(it); scaleItems[k] = it
        }
        let scParent = NSMenuItem(title: "📏 调整萌娃与丹炉大小", action: nil, keyEquivalent: "")
        scParent.submenu = scMenu; menu.addItem(scParent)

        let pMenu = NSMenu()
        for (k, lbl) in [("focus", "🧘 专注办公模式（默认 · 低打扰护专注）"), ("lively", "🎬 活泼展示模式（拍视频 / 炫耀用）")] {
            let it = NSMenuItem(title: lbl, action: #selector(pickPace(_:)), keyEquivalent: "")
            it.representedObject = k; it.state = (k == paceMode) ? .on : .off
            pMenu.addItem(it); paceItems[k] = it
        }
        let pParent = NSMenuItem(title: "⏱️ 动作频率模式（2 档）", action: nil, keyEquivalent: "")
        pParent.submenu = pMenu; menu.addItem(pParent)

        menu.addItem(NSMenuItem.separator())

        let skitMenu = NSMenu()
        let skits: [(String, String)] = [
            ("thunder",     "⚡ 1. 迷你渡劫劈雷"),
            ("talismans",   "🧧 2. 掐诀撒黄符加持"),
            ("drink_milk",  "🍼 3. 坐地吨吨喝灵奶回血"),
            ("bossy",       "👑 4. 三岁半掌门背手放狠话"),
            ("hotpot",      "🍲 5. 丹炉偷偷涮火锅"),
            ("radish",      "💨 6. 施法翻车变大白萝卜"),
            ("dragon_ride", "🐉 7. 骑迷你胖小龙巡逻"),
            ("mirror",      "🪞 8. 掏小铜镜臭美晃脑袋"),
            ("cheer_flag",  "🚩 9. 举小红旗呐喊加油"),
            ("umbrella",    "☔ 10. 打雷撑油纸伞挡雷"),
            ("sword_duo",   "⚔️ 双娃 3D 御剑兜风"),
            ("woodfish",    "🥁 敲木鱼（功德+1 / Bug-1）"),
            ("edge_peek",   "👀 扒屏幕边沿「探头杀」"),
            ("train_walk",  "🚂 排小火车全屏巡山"),
            ("find_loot",   "🎁 溜达开盲盒捡灵石"),
            ("sect_party",  "🎉 三连成丹 · 宗门蹦迪狂欢"),
            ("water_break", "💧 久坐喝水护肝提醒"),
            ("night_lantern","🏮 深夜提灯笼催睡彩蛋"),
            ("boom",        "💥 炸炉双人焦黑甩锅"),
        ]
        for (key, label) in skits {
            let it = NSMenuItem(title: label, action: #selector(triggerSkit(_:)), keyEquivalent: "")
            it.representedObject = key
            skitMenu.addItem(it)
        }
        let skitParent = NSMenuItem(title: "🎬 点播全部 18 套动作剧场", action: nil, keyEquivalent: "")
        skitParent.submenu = skitMenu; menu.addItem(skitParent)

        menu.addItem(NSMenuItem.separator())

        miRoam = NSMenuItem(title: "🚶 全屏自由溜达巡山", action: #selector(toggleRoam), keyEquivalent: "")
        miRoam.state = roamOn ? .on : .off; menu.addItem(miRoam)

        miChase = NSMenuItem(title: "🖱️ 开启追鼠标急刹车", action: #selector(toggleChase), keyEquivalent: "")
        miChase.state = chaseCursorOn ? .on : .off; menu.addItem(miChase)

        miLock = NSMenuItem(title: "锁定防误触（全屏 100% 鼠标穿透）", action: #selector(toggleLock), keyEquivalent: "")
        miLock.state = isClickThroughLocked ? .on : .off; menu.addItem(miLock)

        miSound = NSMenuItem(title: "开启软萌音效", action: #selector(toggleSound), keyEquivalent: "")
        miSound.state = soundOn ? .on : .off; menu.addItem(miSound)

        miAutoStart = NSMenuItem(title: "🚀 开机自动启动", action: #selector(toggleAutoStart), keyEquivalent: "")
        miAutoStart.state = launchAtLoginOn ? .on : .off; menu.addItem(miAutoStart)

        miHide = NSMenuItem(title: "暂时隐身", action: #selector(toggleHideAll), keyEquivalent: "")
        menu.addItem(miHide)

        menu.addItem(NSMenuItem(title: "重置全部默认位置", action: #selector(resetPos), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "退出青云宗萌娃", action: #selector(quitApp), keyEquivalent: "q"))

        statusItem.menu = menu
    }

    private func setupSmartHitTestTimer() {
        mouseTrackerTimer = Timer.scheduledTimer(withTimeInterval: 0.045, repeats: true) { [weak self] _ in
            guard let self = self, !self.isHiddenAll else { return }
            let pt = NSEvent.mouseLocation
            let f = self.mainWin.frame
            let insideScreen = f.contains(pt)

            if insideScreen {
                let localX = pt.x - f.origin.x
                let localY = f.height - (pt.y - f.origin.y)
                let p = CGPoint(x: localX, y: localY)

                // Forward global cursor coordinates into transparent WebView so chase-cursor & hotpot catch work even with 99% click-through!
                self.cursorPushTick += 1
                let moved = hypot(p.x - self.lastPushedCursor.x, p.y - self.lastPushedCursor.y) > 2.5
                let shouldPush = self.chaseCursorOn ? moved : (moved && self.cursorPushTick % 4 == 0)
                if shouldPush {
                    self.lastPushedCursor = p
                    self.sendToMainJS("window.PetEngine && window.PetEngine.onGlobalCursor", payload: [
                        "x": Int(p.x), "y": Int(p.y)
                    ])
                }

                if self.isClickThroughLocked {
                    if !self.mainWin.ignoresMouseEvents { self.mainWin.ignoresMouseEvents = true }
                    return
                }
                let inside = self.hitBoxes.contains { $0.contains(p) }
                if self.mainWin.ignoresMouseEvents == inside {
                    self.mainWin.ignoresMouseEvents = !inside
                }
            } else {
                if !self.mainWin.ignoresMouseEvents { self.mainWin.ignoresMouseEvents = true }
            }
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let cmd = body["cmd"] as? String else { return }

        switch cmd {
        case "hitBoxes":
            if let arr = body["rects"] as? [[String: Any]] {
                self.hitBoxes = arr.compactMap { r in
                    guard let x = r["x"] as? Double, let y = r["y"] as? Double,
                          let w = r["w"] as? Double, let h = r["h"] as? Double else { return nil }
                    return CGRect(x: x, y: y, width: w, height: h)
                }
            }
        case "contextMenu":
            if let menu = statusItem.menu {
                menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            }
        case "savePos":
            if let cx = body["cx"] as? Double, let cy = body["cy"] as? Double {
                UserDefaults.standard.set(cx, forKey: "v4_cx"); UserDefaults.standard.set(cy, forKey: "v4_cy")
            }
            if let lx = body["lx"] as? Double, let ly = body["ly"] as? Double {
                UserDefaults.standard.set(lx, forKey: "v4_lx"); UserDefaults.standard.set(ly, forKey: "v4_ly")
            }
            if let rx = body["rx"] as? Double, let ry = body["ry"] as? Double {
                UserDefaults.standard.set(rx, forKey: "v4_rx"); UserDefaults.standard.set(ry, forKey: "v4_ry")
            }
            if let mx = body["mx"] as? Double, let my = body["my"] as? Double {
                UserDefaults.standard.set(mx, forKey: "v4_mx"); UserDefaults.standard.set(my, forKey: "v4_my")
            }
        case "ready":
            let sf = mainWin.frame
            let defCX = Double(sf.width - 230), defCY = Double(sf.height - 132)
            let cx = UserDefaults.standard.object(forKey: "v4_cx") as? Double ?? defCX
            let cy = UserDefaults.standard.object(forKey: "v4_cy") as? Double ?? defCY
            let lx = UserDefaults.standard.object(forKey: "v4_lx") as? Double ?? (cx - 64)
            let ly = UserDefaults.standard.object(forKey: "v4_ly") as? Double ?? cy
            let rx = UserDefaults.standard.object(forKey: "v4_rx") as? Double ?? (cx + 64)
            let ry = UserDefaults.standard.object(forKey: "v4_ry") as? Double ?? cy
            let mx = UserDefaults.standard.object(forKey: "v4_mx") as? Double ?? 279.0
            let my = UserDefaults.standard.object(forKey: "v4_my") as? Double ?? 360.0
            sendToMainJS("window.PetEngine && window.PetEngine.initState", payload: [
                "w": Int(sf.width), "h": Int(sf.height),
                "cx": cx, "cy": cy, "lx": lx, "ly": ly, "rx": rx, "ry": ry, "mx": mx, "my": my,
                "leftChar": leftChar, "rightChar": rightChar,
                "leftOutfit": leftOutfit, "rightOutfit": rightOutfit,
                "scaleMode": scaleMode, "pace": paceMode,
                "roam": roamOn, "chase": chaseCursorOn, "sound": soundOn,
            ])
        default:
            break
        }
    }

    private func updateStatusBarStats(_ st: [String: Any]) {
        let pills = st["pills"] as? Int ?? 0
        let booms = st["booms"] as? Int ?? 0
        statusItem.button?.title = "🍼青云宗 · ✨\(pills)"
        miPillBoom.title = "✨ 成丹 \(pills) 炉  |  💥 炸炉 \(booms) 次"
    }

    private func sendToMainJS(_ fn: String, payload: Any) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        mainWeb.evaluateJavaScript("\(fn)(\(json));", completionHandler: nil)
    }

    @objc private func demoFlyingPill() { sendToMainJS("window.PetEngine && window.PetEngine.demoFlyingPill", payload: [:]) }
    @objc private func pinMiniForPlacement() { sendToMainJS("window.PetEngine && window.PetEngine.pinMiniForPlacement", payload: [:]) }

    @objc private func randomPair() {
        let keys = AppDelegate.charCatalog.map { $0.0 }.shuffled()
        leftChar = keys[0]; rightChar = keys[1]
        leftOutfit = Int.random(in: 0...2); rightOutfit = Int.random(in: 0...2)
        syncCharMenus()
        UserDefaults.standard.set(leftChar, forKey: "v4_leftChar")
        UserDefaults.standard.set(rightChar, forKey: "v4_rightChar")
        UserDefaults.standard.set(leftOutfit, forKey: "v4_leftOutfit")
        UserDefaults.standard.set(rightOutfit, forKey: "v4_rightOutfit")
        sendToMainJS("window.PetEngine && window.PetEngine.setActors", payload: [
            "leftChar": leftChar, "rightChar": rightChar, "leftOutfit": leftOutfit, "rightOutfit": rightOutfit
        ])
    }

    private func syncCharMenus() {
        for (k, it) in leftCharItems { it.state = (k == leftChar) ? .on : .off }
        for (k, it) in rightCharItems { it.state = (k == rightChar) ? .on : .off }
        for (k, it) in leftOutfitItems { it.state = (k == leftOutfit) ? .on : .off }
        for (k, it) in rightOutfitItems { it.state = (k == rightOutfit) ? .on : .off }
    }

    @objc private func pickLeftChar(_ sender: NSMenuItem) {
        guard let k = sender.representedObject as? String else { return }
        leftChar = k; UserDefaults.standard.set(k, forKey: "v4_leftChar"); syncCharMenus()
        sendToMainJS("window.PetEngine && window.PetEngine.setActors", payload: [
            "leftChar": leftChar, "rightChar": rightChar, "leftOutfit": leftOutfit, "rightOutfit": rightOutfit
        ])
    }

    @objc private func pickRightChar(_ sender: NSMenuItem) {
        guard let k = sender.representedObject as? String else { return }
        rightChar = k; UserDefaults.standard.set(k, forKey: "v4_rightChar"); syncCharMenus()
        sendToMainJS("window.PetEngine && window.PetEngine.setActors", payload: [
            "leftChar": leftChar, "rightChar": rightChar, "leftOutfit": leftOutfit, "rightOutfit": rightOutfit
        ])
    }

    @objc private func pickLeftOutfit(_ sender: NSMenuItem) {
        leftOutfit = sender.tag; UserDefaults.standard.set(leftOutfit, forKey: "v4_leftOutfit"); syncCharMenus()
        sendToMainJS("window.PetEngine && window.PetEngine.setActors", payload: [
            "leftChar": leftChar, "rightChar": rightChar, "leftOutfit": leftOutfit, "rightOutfit": rightOutfit
        ])
    }

    @objc private func pickRightOutfit(_ sender: NSMenuItem) {
        rightOutfit = sender.tag; UserDefaults.standard.set(rightOutfit, forKey: "v4_rightOutfit"); syncCharMenus()
        sendToMainJS("window.PetEngine && window.PetEngine.setActors", payload: [
            "leftChar": leftChar, "rightChar": rightChar, "leftOutfit": leftOutfit, "rightOutfit": rightOutfit
        ])
    }

    @objc private func pickScale(_ sender: NSMenuItem) {
        guard let k = sender.representedObject as? String else { return }
        scaleMode = k; UserDefaults.standard.set(k, forKey: "v5_scaleMode")
        for (sk, it) in scaleItems { it.state = (sk == k) ? .on : .off }
        sendToMainJS("window.PetEngine && window.PetEngine.setScale", payload: ["mode": k])
    }

    @objc private func pickPace(_ sender: NSMenuItem) {
        guard let k = sender.representedObject as? String else { return }
        paceMode = k; UserDefaults.standard.set(k, forKey: "v5_paceMode")
        for (pk, it) in paceItems { it.state = (pk == k) ? .on : .off }
        sendToMainJS("window.PetEngine && window.PetEngine.setPace", payload: ["mode": k])
    }

    @objc private func triggerSkit(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        sendToMainJS("window.PetEngine && window.PetEngine.playSkit", payload: ["skit": key])
    }

    @objc private func toggleRoam() {
        roamOn.toggle(); miRoam.state = roamOn ? .on : .off
        UserDefaults.standard.set(roamOn, forKey: "v5_roamOn")
        sendToMainJS("window.PetEngine && window.PetEngine.setRoam", payload: ["on": roamOn])
    }

    @objc private func toggleChase() {
        chaseCursorOn.toggle(); miChase.state = chaseCursorOn ? .on : .off
        UserDefaults.standard.set(chaseCursorOn, forKey: "v5_chaseOn")
        sendToMainJS("window.PetEngine && window.PetEngine.setChaseCursor", payload: ["on": chaseCursorOn])
    }

    @objc private func toggleLock() {
        isClickThroughLocked.toggle(); miLock.state = isClickThroughLocked ? .on : .off
        UserDefaults.standard.set(isClickThroughLocked, forKey: "v5_lockOn")
        mainWin.ignoresMouseEvents = isClickThroughLocked
    }

    @objc private func toggleSound() {
        soundOn.toggle(); miSound.state = soundOn ? .on : .off
        UserDefaults.standard.set(soundOn, forKey: "v5_soundOn")
        sendToMainJS("window.PetEngine && window.PetEngine.setSound", payload: ["on": soundOn])
    }

    @objc private func toggleAutoStart() {
        let fm = FileManager.default
        if launchAtLoginOn {
            try? fm.removeItem(at: launchAgentURL)
            launchAtLoginOn = false
        } else {
            let exePath = Bundle.main.executablePath ?? CommandLine.arguments[0]
            let dir = launchAgentURL.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "Label": "com.qingyunzong.pet",
                "ProgramArguments": [exePath],
                "RunAtLoad": true,
                "KeepAlive": false,
            ]
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: launchAgentURL)
                launchAtLoginOn = true
            }
        }
        miAutoStart.state = launchAtLoginOn ? .on : .off
    }

    @objc private func toggleHideAll() {
        isHiddenAll.toggle(); miHide.state = isHiddenAll ? .on : .off
        sendToMainJS("window.PetEngine && window.PetEngine.setPaused", payload: ["paused": isHiddenAll])
        if isHiddenAll { mainWin.orderOut(nil) } else { mainWin.orderFrontRegardless() }
    }

    @objc private func resetPos() {
        let sf = mainWin.frame
        let cx = Double(sf.width - 230), cy = Double(sf.height - 132)
        let lx = cx - 64, ly = cy, rx = cx + 64, ry = cy, mx = 279.0, my = 360.0
        UserDefaults.standard.set(cx, forKey: "v4_cx"); UserDefaults.standard.set(cy, forKey: "v4_cy")
        UserDefaults.standard.set(lx, forKey: "v4_lx"); UserDefaults.standard.set(ly, forKey: "v4_ly")
        UserDefaults.standard.set(rx, forKey: "v4_rx"); UserDefaults.standard.set(ry, forKey: "v4_ry")
        UserDefaults.standard.set(mx, forKey: "v4_mx"); UserDefaults.standard.set(my, forKey: "v4_my")
        sendToMainJS("window.PetEngine && window.PetEngine.resetPos", payload: [
            "cx": cx, "cy": cy, "lx": lx, "ly": ly, "rx": rx, "ry": ry, "mx": mx, "my": my
        ])
    }

    @objc private func quitApp() {
        httpBridge.stop()
        monitor.stop()
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
