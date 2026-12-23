import Cocoa
import QuartzCore

// MARK: - Private Touch Bar API (the same calls Pock / MTMR use to own the Touch Bar globally)

enum PrivateTouchBar {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    static func setControlStripPresence(_ id: NSTouchBarItem.Identifier, _ on: Bool) {
        guard let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        typealias F = @convention(c) (CFString, Bool) -> Void
        unsafeBitCast(sym, to: F.self)(id.rawValue as CFString, on)
    }

    static func showCloseBox(_ on: Bool) {
        guard let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        typealias F = @convention(c) (Bool) -> Void
        unsafeBitCast(sym, to: F.self)(on)
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard let m = class_getClassMethod(NSTouchBarItem.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBarItem.self, sel, item)
    }

    static func present(_ bar: NSTouchBar, trayId: NSTouchBarItem.Identifier) {
        let sel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar, trayId.rawValue as NSString)
    }

    static func minimize(_ bar: NSTouchBar) {
        let sel = NSSelectorFromString("minimizeSystemModalTouchBar:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar)
    }
}

// MARK: - Status model (reads the files the Codex hook writes)

final class StatusModel {
    struct Session { var id: String; var state: String; var since: Double; var workStart: Double; var updated: Double; var tool: String }

    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex-buddy/sessions")
    static let doneHold: Double = 60         // wave the flag this long, then go back to idle
    static let staleWorking: Double = 20 * 60

    private(set) var mood: Mood = .idle
    private(set) var animStart = CACurrentMediaTime()
    private(set) var sessions: [Session] = []
    private var lastPoll = 0.0
    private var preview: (mood: Mood, until: Double)?
    /// What a menu preview shows on top of the mood (activity, celebration, night...).
    struct PreviewExtras { var celebration: Celebration = .normal; var night = false; var workSecs: Double = 30 }
    private var previewExtras = PreviewExtras()
    var onMoodChange: ((Mood) -> Void)?

    func tick() {
        let now = CACurrentMediaTime()
        guard now - lastPoll >= 0.4 else { return }
        lastPoll = now
        sessions = Self.readSessions()
        var m = computeMood()
        if let p = preview {
            if now < p.until { m = p.mood } else { preview = nil }
        }
        setMood(m)
    }

    func startPreview(_ m: Mood, extras: PreviewExtras = PreviewExtras()) {
        previewExtras = extras
        preview = (m, CACurrentMediaTime() + (m == .done ? 20 : (extras.workSecs > 600 ? 26 : 12)))
        mood = m == .idle ? .working : .idle   // force a change so the animation restarts
        lastPoll = 0
        tick()
    }

    private func setMood(_ m: Mood) {
        guard m != mood else { return }
        mood = m
        animStart = CACurrentMediaTime()
        onMoodChange?(m)
    }

    private static func readSessions() -> [Session] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let now = Date().timeIntervalSince1970
        var out: [Session] = []
        for f in files where !f.hasPrefix(".") {
            let url = dir.appendingPathComponent(f)
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parts = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 4).map(String.init)
            guard parts.count >= 4, let since = Double(parts[1]), let ws = Double(parts[2]), let up = Double(parts[3]) else { continue }
            if now - up > 12 * 3600 { try? fm.removeItem(at: url); continue }   // abandoned session
            out.append(Session(id: f, state: parts[0], since: since, workStart: ws, updated: up, tool: parts.count > 4 ? parts[4] : ""))
        }
        return out
    }

    var working: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "working" && now - $0.updated < Self.staleWorking }
    }
    var waiting: [Session] { sessions.filter { $0.state == "waiting" } }
    var done: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "done" && now - $0.since < Self.doneHold }
    }

    private func computeMood() -> Mood {
        if !waiting.isEmpty { return .waiting }
        if !working.isEmpty { return .working }
        if !done.isEmpty { return .done }
        return .idle
    }

    // MARK: Details (shown when you long-press the logo)

    private let reader = TranscriptReader()
    private var detailCache: (at: Double, sid: String?, details: SessionDetails?, limits: Limits?)?

    /// The session the bar is currently about: the one driving the mood, else the most recent.
    var focusSession: Session? {
        let group: [Session]
        switch mood {
        case .waiting: group = waiting
        case .working: group = working
        case .done: group = done
        case .idle: group = sessions
        }
        return (group.isEmpty ? sessions : group).max { $0.updated < $1.updated }
    }

    func detailInfo() -> (SessionDetails?, Limits?) {
        let now = CACurrentMediaTime()
        let sid = focusSession?.id
        if let c = detailCache, now - c.at < 1, c.sid == sid { return (c.details, c.limits) }
        var d: SessionDetails?
        if let sid {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            if let lines = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n"), lines.count > 1 {
                var info = reader.details(transcript: lines[0]) ?? SessionDetails()
                // Lines 5-6 come from the hook; a session last seen by an older hook only has its folder.
                info.project = lines.count > 5 ? lines[4] : (lines[1] as NSString).lastPathComponent
                info.branch = lines.count > 5 ? lines[5] : ""
                d = info
            }
        }
        var l: Limits?
        if let d { l = Limits.read(details: d) }
        detailCache = (now, sid, d, l)
        return (d, l)
    }

    // MARK: Jump to the session (tap)

    /// Brings the app running the focus session to the front (Terminal, iTerm, VS Code...).
    func activateFocusApp() {
        if let sid = focusSession?.id { activate(sessionId: sid); return }
        focusApp()?.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
    }

    /// Jumps to the app hosting one session (Terminal, VS Code...).
    func activate(sessionId sid: String) {
        (Self.hostApp(meta(sid)) ?? focusApp())?.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
    }

    /// The hook's notes on a session: transcript, cwd, app, ancestor pids, project, branch, project commands.
    func meta(_ sid: String) -> [String] {
        let url = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
        return (try? String(contentsOf: url, encoding: .utf8))?.components(separatedBy: "\n") ?? []
    }

    /// The GUI app hosting a session: walk up from its first ancestor still alive, else its bundle id.
    private static func hostApp(_ lines: [String]) -> NSRunningApplication? {
        let pids = (lines.count > 3 ? lines[3] : "").split(separator: " ").compactMap { pid_t($0) }
        if let live = pids.first(where: { kill($0, 0) == 0 }), let app = guiApp(above: live) { return app }
        if lines.count > 2, !lines[2].isEmpty {
            return NSRunningApplication.runningApplications(withBundleIdentifier: lines[2]).first
        }
        return nil
    }

    func focusApp() -> NSRunningApplication? {
        focusSession.flatMap { Self.hostApp(meta($0.id)) }
    }

    /// Where a slash command should go: the app you're in, if it runs a Codex session (its most
    /// recent one), else the app of the session the bar is about.
    func commandTarget() -> (app: NSRunningApplication?, meta: [String]) {
        if let front = NSWorkspace.shared.frontmostApplication {
            for s in sessions.sorted(by: { $0.updated > $1.updated }) {
                let lines = meta(s.id)
                if Self.hostApp(lines)?.processIdentifier == front.processIdentifier { return (front, lines) }
            }
        }
        return (focusApp(), focusSession.map { meta($0.id) } ?? [])
    }

    private static func guiApp(above pid: pid_t) -> NSRunningApplication? {
        var p = pid
        for _ in 0..<20 where p > 1 {
            if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy == .regular { return app }
            p = parentPid(p)
        }
        return nil
    }

    private static func parentPid(_ pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    // MARK: Text for the bar

    func scene() -> Scene {
        let t = CACurrentMediaTime() - animStart
        let now = Date().timeIntervalSince1970
        let isPreview = preview != nil
        let x = previewExtras
        let heavy = !isPreview && (focusContextPct() ?? 0) >= 80
        switch mood {
        case .idle:
            let night = isPreview ? x.night : Self.isNight()
            var sc = Scene(mood: .idle, t: t, title: night ? "Sleeping" : "Ready",
                           subtitle: night ? "Waiting for your prompt · zzz" : "Waiting for your prompt")
            sc.night = night
            return sc
        case .waiting:
            let n = waiting.count
            return Scene(mood: .waiting, t: t, title: "Needs you",
                         subtitle: n > 1 ? "\(n) sessions are asking for permission" : "Codex is asking for permission")
        case .working:
            let dots = String(repeating: ".", count: Int(t * 2.5) % 4)
            let w = working.sorted { $0.updated > $1.updated }
            var sub: String
            var workSecs = 0.0
            if let s = w.first, !isPreview {
                workSecs = now - s.workStart
                sub = "\(Self.label(for: s.tool)) · \(Self.duration(workSecs))"
                if w.count > 1 { sub += " · \(w.count) sessions" }
            } else {
                workSecs = x.workSecs + t
                sub = "Running a command · \(Self.duration(t))"
            }
            if heavy { sub = "Context nearly full · " + sub }
            // A new spinner verb every few seconds, starting somewhere different each prompt.
            let seed = Int(working.first?.workStart ?? 0) % SpinnerVerbs.all.count
            let verb = SpinnerVerbs.all[(seed + Int(t / 3.2) * 11) % SpinnerVerbs.all.count]  // 11 is coprime with the count (27), so every verb comes up
            var sc = Scene(mood: .working, t: t, title: verb + dots, subtitle: sub)
            sc.workSecs = workSecs
            return sc
        case .done:
            var sub = "All finished"
            var cel = isPreview ? x.celebration : .normal
            if let s = done.max(by: { $0.since < $1.since }), !isPreview, s.workStart > 0, s.since > s.workStart {
                sub = "Finished in \(Self.duration(s.since - s.workStart))"
                cel = celebration(sessionId: s.id, since: s.workStart)
            }
            switch cel {
            case .push: sub = "Pushed · " + sub
            case .commit: sub = "Committed · " + sub
            case .tests: sub = "Tests passed · " + sub
            case .normal: break
            }
            return Scene(mood: .done, t: t, title: "Done!", subtitle: sub)
        }
    }

    /// 11 pm to 6 am (switch off with `defaults write io.github.diegowcamorim.codexbuddy nightMode -bool NO`).
    static func isNight() -> Bool {
        guard UserDefaults.standard.object(forKey: "nightMode") as? Bool ?? true else { return false }
        let h = Calendar.current.component(.hour, from: Date())
        return h >= 23 || h < 6
    }

    /// Context of the session the bar is about, in percent.
    func focusContextPct() -> Double? {
        let (d, l) = detailInfo()
        guard let d, d.contextTokens > 0, let lim = l?.contextLimit, lim > 0 else { return nil }
        return 100 * Double(d.contextTokens) / Double(lim)
    }

    /// A few characters for small spaces (the island's right side): time at work, "!" or "✓".
    func shortStatus() -> (String, NSColor) {
        switch mood {
        case .idle: return ("", .clear)
        case .waiting: return ("!", NSColor(srgbRed: 1, green: 0.62, blue: 0.2, alpha: 1))
        case .done: return ("✓", NSColor(srgbRed: 0.45, green: 0.85, blue: 0.5, alpha: 1))
        case .working:
            let secs: Double
            if preview == nil, let s = working.max(by: { $0.updated < $1.updated }) {
                secs = Date().timeIntervalSince1970 - s.workStart
            } else {
                secs = CACurrentMediaTime() - animStart
            }
            let s = Int(max(0, secs))
            return (s < 60 ? "\(s)s" : s < 3600 ? "\(s / 60)m" : "\(s / 3600)h", NSColor(white: 1, alpha: 0.8))
        }
    }

    private var celebrationCache: [String: (at: Double, kind: Celebration)] = [:]
    /// What a finished turn achieved, from the events the hook logged (git push, commit, passing tests).
    func celebration(sessionId sid: String, since: Double) -> Celebration {
        let now = CACurrentMediaTime()
        if let c = celebrationCache[sid], now - c.at < 2 { return c.kind }
        let url = Self.dir.deletingLastPathComponent().appendingPathComponent("events/\(sid)")
        var best = Celebration.normal
        let rank: [Celebration: Int] = [.normal: 0, .tests: 1, .commit: 2, .push: 3]
        for line in ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count >= 2, let ts = Double(parts[1]), ts >= since - 1 else { continue }
            let k: Celebration = parts[0] == "push" ? .push : parts[0] == "commit" ? .commit : parts[0] == "tests" ? .tests : .normal
            if rank[k]! > rank[best]! { best = k }
        }
        celebrationCache[sid] = (now, best)
        return best
    }

    static func label(for tool: String) -> String {
        switch tool {
        case "": return "Thinking"
        case "Bash", "BashOutput", "KillShell": return "Running a command"
        case "Edit", "MultiEdit", "Write", "NotebookEdit", "apply_patch": return "Editing files"
        case "Read": return "Reading files"
        case "Grep", "Glob", "LS": return "Searching the code"
        case "WebFetch", "WebSearch": return "Browsing the web"
        case "Task", "Agent": return "Running a subagent"
        case "TodoWrite": return "Planning"
        default: return tool.hasPrefix("mcp__") ? "Using a tool" : tool
        }
    }

    static func duration(_ s: Double) -> String {
        let s = Int(max(0, s))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}

// MARK: - Spinner verbs (playful words shown while Codex works)

enum SpinnerVerbs {
    // Only words of similar width (about 65-86 pt at the title font), so the subtitle column
    // stays tight: no gap left by one very long word, no tiny ones that look lost.
    static let all = [
        "Forging", "Herding", "Stewing", "Brewing", "Ideating", "Crafting", "Honking",
        "Hustling", "Whirring", "Thinking", "Doodling", "Noodling", "Hatching",
        "Finagling", "Churning", "Shucking", "Puttering", "Tinkering", "Moseying", "Conjuring",
        "Mustering", "Wrangling", "Pondering", "Crunching", "Cogitating", "Marinating", "Simmering",
    ]
}

// MARK: - Views

final class BarView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // clickable in the island
    let model: StatusModel
    let compact: Bool
    var onTap: (() -> Void)?
    /// Tap with its position; return true when handled (then onTap is skipped).
    var onTapAt: ((CGPoint) -> Bool)?
    var onLongPress: (() -> Void)?
    private var swallowTap = false
    /// Full bar only: show model / context / usage instead of the status text.
    var detailsUntil: Double = 0
    var showingDetails: Bool { !compact && CACurrentMediaTime() < detailsUntil }
    func toggleDetails() { detailsUntil = showingDetails ? 0 : CACurrentMediaTime() + 15 }

    init(model: StatusModel, compact: Bool) {
        self.model = model
        self.compact = compact
        super.init(frame: NSRect(x: 0, y: 0, width: compact ? 46 : BarView.fullWidth, height: 30))
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        let hold = NSPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.allowedTouchTypes = .direct
        hold.minimumPressDuration = 0.45
        addGestureRecognizer(hold)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Room for the page + the page switcher (100 + 8). The 15"/16" Touch Bar has 660 pt for apps; the 13" one
    /// (2008 px, not 2170) about 81 pt less, and the switcher buttons would be dropped if the page didn't shrink.
    /// Override with `defaults write io.github.diegowcamorim.codexbuddy pageWidth -float <pt>`.
    static let fullWidth: CGFloat = {
        if let w = UserDefaults.standard.object(forKey: "pageWidth") as? Double, w >= 300 { return CGFloat(w) }
        return smallTouchBar ? 467 : 552
    }()

    /// 13-inch MacBook Pros with a Touch Bar (2016-2022).
    static var smallTouchBar: Bool {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        let model = String(cString: buf)
        return ["MacBookPro13,2", "MacBookPro13,1", "MacBookPro14,2", "MacBookPro15,2", "MacBookPro15,4",
                "MacBookPro16,2", "MacBookPro16,3", "MacBookPro17,1", "Mac14,7",
                "MacBookPro16,1", "MacBookPro16,4"].contains(model)   // the 16-inch (2019) is 2008 px too
    }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: compact ? 46 : Self.fullWidth, height: 30) }

    @objc private func tapped(_ g: NSClickGestureRecognizer) {
        if swallowTap { swallowTap = false; return }   // the finger-up that ended a long press
        if onTapAt?(g.location(in: self)) == true { return }
        onTap?()
    }

    @objc private func held(_ g: NSPressGestureRecognizer) {
        guard g.state == .began else { return }
        swallowTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.swallowTap = false }
        onLongPress?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        if model.mood == .waiting {
            // Pulse the background orange so it's seen from the corner of the eye.
            let t = model.scene().t
            let k = 0.5 + 0.5 * sin(t * 2 * .pi / 1.2)
            let a = t < 10 ? 0.12 + 0.2 * k : 0.06 + 0.08 * k
            c.setFillColor(CGColor(srgbRed: 1, green: 0.55, blue: 0.15, alpha: CGFloat(a)))
            c.fill(bounds)
        }
        if showingDetails {
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            let (d, l) = model.detailInfo()
            DetailsRenderer.draw(c, bounds: bounds, details: d, limits: l)
        } else if compact {
            Renderer.draw(c, bounds: bounds, scene: model.scene(), compact: true)
        } else {
            Renderer.draw(c, bounds: bounds, scene: model.scene(), compact: false)
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuDelegate {
    let model = StatusModel()
    let trayId = NSTouchBarItem.Identifier("io.github.diegowcamorim.codexbuddy.tray")
    let mainId = NSTouchBarItem.Identifier("io.github.diegowcamorim.codexbuddy.main")
    let navId = NSTouchBarItem.Identifier("io.github.diegowcamorim.codexbuddy.nav")
    var bar: NSTouchBar!
    var trayView: BarView!
    var fullView: BarView!
    var statusItem: NSStatusItem!

    // Pages: the logo (status), "/" (slash commands) and stats, switched from the right of the bar.
    enum Page: Int { case status, commands, stats }
    private(set) var page: Page = .status
    let pageHost = NSView()
    let commandsPage = CommandsPage(frame: .zero)
    let today = TodayStats()
    var statsView: StatsView!
    var nav: NSSegmentedControl!
    static let navWidth: CGFloat = 100

    /// Press Return after typing a command (off: it's typed and you press Return yourself).
    var runCommands: Bool {
        get { UserDefaults.standard.object(forKey: "runCommands") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "runCommands") }
    }
    var timer: Timer?
    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    /// Bring the bar back on every status change, Ready included. Closing it with Hide
    /// still works: it stays closed until Codex's status next changes.
    var keepShowing: Bool {
        get { UserDefaults.standard.object(forKey: "keepShowing") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepShowing") }
    }
    let keepItem = NSMenuItem(title: "Keep on Touch Bar", action: nil, keyEquivalent: "")
    /// While any screenshot UI is on screen (⌘⇧3 thumbnail, ⌘⇧4 crosshair, ⌘⇧5 toolbar, ⌘⇧6),
    /// the bar steps aside so the Touch Bar shows the screenshot controls (Cancel, Options...).
    private var steppedAside = false
    private var lastScreenshotCheck = 0.0
    private static let screenshotApps: Set<String> = ["com.apple.screencaptureui", "com.apple.screencapture", "com.apple.Screenshot"]

    /// Checks window owners only (no window titles or contents, so no Screen Recording permission).
    private static func screenshotOnScreen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { w in
            let name = (w[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            if name.contains("screencapture") || name == "screenshot" { return true }
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t else { return false }
            return screenshotApps.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
        }
    }

    private func checkScreenshot() {
        let now = CACurrentMediaTime()
        guard now - lastScreenshotCheck > 0.4 else { return }
        lastScreenshotCheck = now
        let on = Self.screenshotOnScreen()
        if on, !steppedAside {
            steppedAside = true
            PrivateTouchBar.minimize(bar)
        } else if !on, steppedAside {
            steppedAside = false
            if keepShowing { showBar() }
        }
    }

    var autoShow: Bool {
        get { UserDefaults.standard.object(forKey: "autoShow") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoShow") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        Renderer.workingTitleWidth = SpinnerVerbs.all
            .map { NSAttributedString(string: $0 + "...", attributes: [.font: titleFont]).size().width }
            .max() ?? 82
        fullView = BarView(model: model, compact: false)
        fullView.widthAnchor.constraint(equalToConstant: BarView.fullWidth).isActive = true
        trayView = BarView(model: model, compact: true)
        trayView.widthAnchor.constraint(equalToConstant: 46).isActive = true
        // Tap: show the bar. Long-press: model / context / usage details.
        trayView.onTap = { [weak self] in self?.showBar() }
        trayView.onLongPress = { [weak self] in
            self?.showBar()
            self?.setPage(.status)
            self?.fullView.detailsUntil = CACurrentMediaTime() + 15
        }
        fullView.onTap = { [weak self] in self?.model.activateFocusApp() }
                fullView.onLongPress = { [weak self] in self?.fullView.toggleDetails() }
        setupPages()

        if useScreenTop {
            // No Touch Bar (or you'd rather see it on screen): the same pages live in the island instead.
            island = Island(model: model, pageHost: pageHost, nav: nav, pageWidth: BarView.fullWidth, navWidth: Self.navWidth)
        } else {
            bar = NSTouchBar()
            bar.delegate = self
            bar.defaultItemIdentifiers = [mainId, navId]

            let tray = NSCustomTouchBarItem(identifier: trayId)
            tray.view = trayView
            PrivateTouchBar.addSystemTrayItem(tray)
            PrivateTouchBar.setControlStripPresence(trayId, true)
            PrivateTouchBar.showCloseBox(false)   // no ✕: hide the bar from the menu bar icon instead
        }

        setupMenuBar()

        model.onMoodChange = { [weak self] m in
            guard let self, !self.steppedAside else { return }
            if self.keepShowing || (self.autoShow && m != .idle) { self.showBar() }
            if m == .waiting { self.setPage(.status) }   // Codex needs you: show that, whatever page is up
            self.island?.moodChanged(m)
            if m == .waiting, self.soundWaiting { NSSound(named: "Glass")?.play() }
            if m == .done, self.soundDone { NSSound(named: "Hero")?.play() }
        }
        model.tick()
        if onlyWithCodex && !CodexPresence.isRunning() {
            sleep()   // started at login with no Codex around: stay out of sight until it starts
        } else {
            startAnimating()
            showBar()
        }
        watchForCodex()
        updater.onChange = { [weak self] in self?.refreshUpdateUI() }
        updater.start()
    }

    // MARK: Only while Codex is running

    /// Show the bar, the Control Strip logo and the menu bar icon only while Codex is running.
    /// Otherwise everything is hidden and the animation stops.
    var onlyWithCodex: Bool {
        get { UserDefaults.standard.object(forKey: "onlyWithCodex") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "onlyWithCodex") }
    }
    private(set) var asleep = false
    private var goneSince: Double?
    private var presenceTimer: Timer?

    /// Codex starting or quitting is checked every 2 s.
    private func watchForCodex() {
        presenceTimer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.checkForCodex() }
        RunLoop.main.add(presenceTimer!, forMode: .common)
    }

    private func checkForCodex() {
        if !onlyWithCodex || CodexPresence.isRunning() {
            goneSince = nil
            if asleep { wake() }
        } else if !asleep {
            // Wait a moment first, so quitting and restarting Codex doesn't make the bar flicker.
            let now = CACurrentMediaTime()
            if let since = goneSince, now - since >= 3 { sleep() } else if goneSince == nil { goneSince = now }
        }
    }

    private func sleep() {
        asleep = true
        goneSince = nil
        if let island {
            island.hide()
        } else {
            PrivateTouchBar.minimize(bar)
            PrivateTouchBar.setControlStripPresence(trayId, false)
        }
        statusItem.isVisible = false
        timer?.invalidate()
        timer = nil
        setPage(.status)
    }

    private func wake() {
        asleep = false
        if island == nil { PrivateTouchBar.setControlStripPresence(trayId, true) }
        statusItem.isVisible = true
        model.tick()
        startAnimating()
        showBar()
    }

    private func startAnimating() {
        guard timer == nil else { return }
        timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.frame() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    @objc private func toggleOnlyWithCodex(_ sender: NSMenuItem) {
        onlyWithCodex.toggle()
        sender.state = onlyWithCodex ? .on : .off
        checkForCodex()
    }

    private func frame() {
        model.tick()
        if let island { island.tick() } else { checkScreenshot() }
        switch page {
        case .status: fullView.needsDisplay = true
        case .stats:
            today.refresh(ifOlderThan: 15)
            statsView.needsDisplay = true
        case .commands: break
        }
        trayView.needsDisplay = true
    }

    // MARK: Pages

    private func setupPages() {
        statsView = StatsView(model: model, today: today)
        commandsPage.onPick = { [weak self] cmd in self?.send(cmd) }
        pageHost.translatesAutoresizingMaskIntoConstraints = false
        pageHost.widthAnchor.constraint(equalToConstant: BarView.fullWidth).isActive = true
        pageHost.heightAnchor.constraint(equalToConstant: 30).isActive = true
        for v in [fullView!, commandsPage, statsView!] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            pageHost.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: pageHost.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor),
                v.topAnchor.constraint(equalTo: pageHost.topAnchor),
                v.bottomAnchor.constraint(equalTo: pageHost.bottomAnchor),
            ])
        }

        // Three pages: the logo (status), "/" (slash commands) and stats.
        nav = FirstClickSegmentedControl(labels: ["", "/", ""], trackingMode: .selectOne, target: self, action: #selector(navChanged(_:)))
        nav.setImage(Self.menuIcon(), forSegment: 0)
        if let chart = NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: "Stats") {
            nav.setImage(chart, forSegment: 2)
        } else {
            nav.setLabel("Stats", forSegment: 2)
        }
        nav.setLabel("/", forSegment: 1)
        nav.font = .systemFont(ofSize: 17, weight: .semibold)
        for i in 0..<3 { nav.setWidth((Self.navWidth - 8) / 3, forSegment: i) }
        nav.widthAnchor.constraint(equalToConstant: Self.navWidth).isActive = true
        setPage(.status)
    }

    func setPage(_ p: Page) {
        page = p
        fullView.isHidden = p != .status
        commandsPage.isHidden = p != .commands
        statsView.isHidden = p != .stats
        nav.selectedSegment = p.rawValue
        switch p {
        case .commands: loadCommands()
        case .stats: today.refresh(ifOlderThan: 5)
        case .status: break
        }
    }

    @objc private func navChanged(_ sender: NSSegmentedControl) {
        setPage(Page(rawValue: sender.selectedSegment) ?? .status)
    }

    private func loadCommands() { commandsPage.setCommands(CommandCatalog.load()) }

    /// Types "/name" into the app running Codex (bringing it forward first), and Return if that's on.
    private func send(_ cmd: SlashCommand) {
        guard KeyTyper.allowed else {
            KeyTyper.requestAccess()
            commandsPage.toast("Allow Codex Buddy in Settings → Privacy & Security → Accessibility, then tap again", seconds: 5)
            return
        }
        guard let app = model.commandTarget().app else {
            commandsPage.toast("No Codex session found. Start Codex first")
            return
        }
        let text = "/" + cmd.name, run = runCommands
        let name = app.localizedName ?? "Codex"
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            app.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
        }
        // Only type once that app is really in front, so keystrokes never land somewhere else.
        func attempt(_ n: Int) {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                DispatchQueue.main.asyncAfter(deadline: .now() + (n == 0 ? 0 : 0.15)) { [weak self] in
                    KeyTyper.type(text, pressReturn: run) {
                        self?.commandsPage.toast(run ? "Ran \(text) in \(name)" : "Typed \(text) in \(name). Press Return to run it")
                    }
                }
            } else if n < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(n + 1) }
            } else {
                commandsPage.toast("Couldn't bring \(name) to the front. Click it, then tap again")
            }
        }
        attempt(0)
    }

    @objc func showBar() {
        guard !asleep else { return }
        if let island { island.show() } else { PrivateTouchBar.present(bar, trayId: trayId) }
    }
    @objc func hideBar() {
        if let island { island.hide() } else { PrivateTouchBar.minimize(bar) }
    }

    // MARK: Touch Bar or top of screen

    var island: Island?
    /// Show Codex Buddy at the top of the screen (the island) instead of on the Touch Bar.
    /// Always on for Macs without a Touch Bar.
    var useScreenTop: Bool {
        get { !Hardware.hasTouchBar || (UserDefaults.standard.object(forKey: "useScreenTop") as? Bool ?? false) }
        set { UserDefaults.standard.set(newValue, forKey: "useScreenTop") }
    }

    @objc private func toggleScreenTop(_ sender: NSMenuItem) {
        useScreenTop.toggle()
        relaunch()
    }

    /// Switching between the Touch Bar and the island takes a fresh start.
    private func relaunch() {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    @objc private func toggleKeep(_ sender: NSMenuItem) {
        keepShowing.toggle()
        sender.state = keepShowing ? .on : .off
        if keepShowing { showBar() }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: id)
        switch id {
        case mainId: item.view = pageHost
        case navId: item.view = nav
        default: return nil
        }
        return item
    }

    // MARK: Menu bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.isVisible = true   // macOS remembers it hidden from the last time Codex wasn't running
        statusItem.button?.image = Self.menuIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        // Shown only while an update is waiting.
        updateItem.action = #selector(updateNow)
        updateItem.target = self
        updateItem.isHidden = true
        menu.addItem(updateItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: useScreenTop ? "Show Codex Buddy" : "Show on Touch Bar", action: #selector(showBar), keyEquivalent: "").target = self
        menu.addItem(withTitle: useScreenTop ? "Hide Codex Buddy" : "Hide from Touch Bar", action: #selector(hideBar), keyEquivalent: "").target = self
        if Hardware.hasTouchBar {
            let top = menu.addItem(withTitle: "Show at top of screen instead", action: #selector(toggleScreenTop(_:)), keyEquivalent: "")
            top.target = self
            top.state = useScreenTop ? .on : .off
        }
        if useScreenTop { keepItem.title = "Keep showing" }
        keepItem.action = #selector(toggleKeep(_:))
        keepItem.target = self
        keepItem.state = keepShowing ? .on : .off
        menu.addItem(keepItem)
        let auto = menu.addItem(withTitle: "Pop up when status changes", action: #selector(toggleAuto(_:)), keyEquivalent: "")
        auto.target = self
        auto.state = autoShow ? .on : .off
        let run = menu.addItem(withTitle: "Run slash commands right away", action: #selector(toggleRun(_:)), keyEquivalent: "")
        run.target = self
        run.state = runCommands ? .on : .off
        let only = menu.addItem(withTitle: "Only while Codex is running", action: #selector(toggleOnlyWithCodex(_:)), keyEquivalent: "")
        only.target = self
        only.state = onlyWithCodex ? .on : .off
        let sw = menu.addItem(withTitle: "Sound when Codex needs you", action: #selector(toggleSoundWaiting(_:)), keyEquivalent: "")
        sw.target = self; sw.state = soundWaiting ? .on : .off
        let sd = menu.addItem(withTitle: "Sound when Codex finishes", action: #selector(toggleSoundDone(_:)), keyEquivalent: "")
        sd.target = self; sd.state = soundDone ? .on : .off
        menu.addItem(.separator())
        let previewMenu = NSMenu()
        for (i, (title, _)) in Self.previews.enumerated() {
            if title.isEmpty { previewMenu.addItem(.separator()); continue }
            let it = previewMenu.addItem(withTitle: title, action: #selector(preview(_:)), keyEquivalent: "")
            it.target = self
            it.tag = i
        }
        let p = menu.addItem(withTitle: "Preview animation", action: nil, keyEquivalent: "")
        menu.setSubmenu(previewMenu, for: p)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        autoUpdateItem.action = #selector(toggleAutoUpdate(_:))
        autoUpdateItem.target = self
        autoUpdateItem.state = updater.automatic ? .on : .off
        menu.addItem(autoUpdateItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Codex Buddy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        let s = model.scene()
        statusLine.title = "\(s.title.trimmingCharacters(in: CharacterSet(charactersIn: "."))) — \(s.subtitle)"
        refreshUpdateUI()
    }

    // MARK: Updates

    let updater = Updater()
    let updateItem = NSMenuItem(title: "Update Codex Buddy…", action: nil, keyEquivalent: "")
    let autoUpdateItem = NSMenuItem(title: "Check for updates automatically", action: nil, keyEquivalent: "")

    private func refreshUpdateUI() {
        if updater.busy {
            updateItem.title = "Updating Codex Buddy… (it restarts when ready)"
            updateItem.isEnabled = false
        } else if case .available(let n) = updater.state {
            updateItem.title = "Update Codex Buddy… (\(n) new change\(n == 1 ? "" : "s"))"
            updateItem.isEnabled = true
        }
        updateItem.isHidden = !(updater.available || updater.busy)
        // A dot on the menu bar icon while an update is waiting.
        statusItem.button?.image = updater.available ? Self.menuIconWithDot() : Self.menuIcon()
    }

    /// Asks first, then pulls the new version, rebuilds and restarts (install.sh does the restart).
    @objc private func updateNow() {
        let a = NSAlert()
        a.messageText = "Update Codex Buddy?"
        a.informativeText = "It gets the latest version from GitHub (git pull), rebuilds it and restarts. That takes about a minute."
        a.addButton(withTitle: "Update")
        a.addButton(withTitle: "Not Now")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        updater.update { [weak self] why in
            self?.refreshUpdateUI()
            let e = NSAlert()
            e.messageText = "Codex Buddy couldn't update"
            e.informativeText = why + "\n\nThe full log is in ~/.codex-buddy/update.log."
            NSApp.activate(ignoringOtherApps: true)
            e.runModal()
        }
        refreshUpdateUI()
    }

    @objc private func checkForUpdates() {
        updater.check { [weak self] state in
            guard let self else { return }
            switch state {
            case .available: self.updateNow()
            case .upToDate:
                let a = NSAlert()
                a.messageText = "Codex Buddy is up to date"
                a.informativeText = self.updater.version.isEmpty ? "" : "You have the latest version (\(self.updater.version))."
                NSApp.activate(ignoringOtherApps: true)
                a.runModal()
            case .failed(let why):
                let a = NSAlert()
                a.messageText = "Couldn't check for updates"
                a.informativeText = why
                NSApp.activate(ignoringOtherApps: true)
                a.runModal()
            case .unknown: break
            }
        }
    }

    @objc private func toggleAutoUpdate(_ sender: NSMenuItem) {
        updater.automatic.toggle()
        sender.state = updater.automatic ? .on : .off
    }

    private static func menuIconWithDot() -> NSImage {
        let base = menuIcon()
        let img = NSImage(size: base.size, flipped: true) { r in
            base.draw(in: r)
            NSColor(srgbRed: 1, green: 0.62, blue: 0.2, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: r.maxX - 8, y: 0, width: 8, height: 8)).fill()
            return true
        }
        return img
    }

    var soundWaiting: Bool {
        get { UserDefaults.standard.object(forKey: "soundWaiting") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "soundWaiting") }
    }
    var soundDone: Bool {
        get { UserDefaults.standard.object(forKey: "soundDone") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "soundDone") }
    }
    @objc private func toggleSoundWaiting(_ sender: NSMenuItem) { soundWaiting.toggle(); sender.state = soundWaiting ? .on : .off }
    @objc private func toggleSoundDone(_ sender: NSMenuItem) { soundDone.toggle(); sender.state = soundDone ? .on : .off }

    @objc private func toggleAuto(_ sender: NSMenuItem) {
        autoShow.toggle()
        sender.state = autoShow ? .on : .off
    }

    @objc private func toggleRun(_ sender: NSMenuItem) {
        runCommands.toggle()
        sender.state = runCommands ? .on : .off
    }

    private static let previews: [(String, (Mood, StatusModel.PreviewExtras))] = {
        typealias X = StatusModel.PreviewExtras
        return [
            ("Idle", (.idle, X())),
            ("Sleeping (night)", (.idle, X(night: true))),
            ("Needs you", (.waiting, X())),
            ("Working", (.working, X())),
            ("Working, tired (30+ min)", (.working, X(workSecs: 1900))),
            ("Done", (.done, X())),
            ("Done: push", (.done, X(celebration: .push))),
        ]
    }()

    @objc private func preview(_ sender: NSMenuItem) {
        guard Self.previews.indices.contains(sender.tag) else { return }
        let (m, extras) = Self.previews[sender.tag].1
        showBar()
        setPage(.status)
        model.startPreview(m, extras: extras)
        island?.peek(m == .done ? 20 : 12)   // open the island for as long as the preview plays
    }

    private static func menuIcon() -> NSImage {
        let img = NSImage(size: NSSize(width: 26, height: 18), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            Renderer.cutout = true; defer { Renderer.cutout = false }
            Renderer.draw(c, bounds: r.insetBy(dx: 0, dy: 0), scene: Scene(mood: .idle, t: 0, title: "", subtitle: ""), compact: true)
            return true
        }
        img.isTemplate = true   // drawn in the menu bar's own colour
        return img
    }
}

// `CodexBuddy --icon out.png` (run by build.sh): the 1024 px app icon, the logo on a dark rounded square.
if let i = CommandLine.arguments.firstIndex(of: "--icon"), CommandLine.arguments.count > i + 1 {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    c.translateBy(x: 512, y: 512); c.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    c.addPath(CGPath(roundedRect: CGRect(x: -412, y: -412, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil))
    c.setFillColor(CGColor(gray: 0.09, alpha: 1)); c.fillPath()
    Renderer.drawCodexLogo(c, radius: 312)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}

// `CodexBuddy --snapshot out.png`: the bar in each mood, to look at without a Touch Bar.
if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > i + 1 {
    var night = Scene(mood: .idle, t: 1, title: "Sleeping", subtitle: "Waiting for your prompt · zzz"); night.night = true
    let rows = [Scene(mood: .idle, t: 0.3, title: "Ready", subtitle: "Waiting for your prompt"),
                Scene(mood: .working, t: 0.15, title: "Brewing...", subtitle: "Running a command · 42s"),
                Scene(mood: .waiting, t: 0.3, title: "Needs you", subtitle: "Codex is asking for permission"),
                Scene(mood: .done, t: 5, title: "Done!", subtitle: "Pushed · Finished in 3m 12s"), night]
    let w = 400, h = 30, k = 3, gap = 6
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w * k, pixelsHigh: (h + gap) * rows.count * k,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    c.translateBy(x: 0, y: CGFloat(rep.pixelsHigh)); c.scaleBy(x: CGFloat(k), y: -CGFloat(k))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    for (row, s) in rows.enumerated() {
        let r = CGRect(x: 0, y: row * (h + gap), width: w, height: h)
        c.addPath(CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)); c.setFillColor(.black); c.fillPath()
        Renderer.draw(c, bounds: r, scene: s, compact: false)
    }
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}

// `CodexBuddy --check` (run by tests/check.sh): the parsers against real Codex session lines, then exit.
if CommandLine.arguments.contains("--check") {
    let line = #"{"timestamp":"2026-10-25T04:42:02.328Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":39167,"cached_input_tokens":37632,"output_tokens":87,"total_tokens":39254},"model_context_window":258400},"rate_limits":{"primary":{"used_percent":6.0,"window_minutes":10080,"resets_at":1793496299},"secondary":{"used_percent":40.0,"window_minutes":300,"resets_at":1793000000},"plan_type":"prolite"}}}"#
    let turn = #"{"timestamp":"2026-10-25T04:41:00.000Z","type":"turn_context","payload":{"model":"gpt-6-luna","effort":"medium"}}"#
    let file = NSTemporaryDirectory() + "codexbuddy-check-\(getpid()).jsonl"
    try! (turn + "\n" + line + "\n").write(toFile: file, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: file) }
    let d = TranscriptReader().details(transcript: file)
    precondition(d?.model == "gpt-6-luna" && d?.effort == "medium", "model")
    precondition(d?.contextTokens == 39167 && d?.contextLimit == 258400, "context")
    let payload = (try! JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any])["payload"] as! [String: Any]
    let before = Date(timeIntervalSince1970: 1792990000), after = Date(timeIntervalSince1970: 1793100000)
    let u = AccountUsage.parse(payload["rate_limits"], at: before, now: before)
    precondition(u?.week == 6 && u?.weekReset == 1793496299 && u?.fiveHour == 40 && u?.plan == "prolite", "plan usage")
    precondition(AccountUsage.parse(payload["rate_limits"], at: after, now: after)?.fiveHour == nil, "a window that ended is dropped")
    print("check ok")
    // Not a check: what this Mac's own Codex files say right now, to compare with /usage in Codex.
    if let real = AccountUsage.latest() {
        print("codex on this Mac: plan \(real.plan), week \(real.week.map { "\($0)%" } ?? "-"), 5h \(real.fiveHour.map { "\($0)%" } ?? "-"), as of \(real.at)")
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
