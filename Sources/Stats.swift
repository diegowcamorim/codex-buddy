import Cocoa

// MARK: - Plan usage

/// Codex's plan usage, account-wide. Codex writes it in its session files with every reply, so nothing
/// is asked of the network.
struct AccountUsage: Equatable {
    var fiveHour: Double?, fiveReset: Double?
    var week: Double?, weekReset: Double?
    var plan = ""   // as Codex names it, e.g. "plus"
    var at: Date    // when Codex said so

    static let sessions = codexHome.appendingPathComponent("sessions")

    /// `rate_limits` of a token_count event. Its windows are named by length, not fixed:
    /// a day or longer goes in the weekly slot, shorter in the 5-hour one.
    /// ponytail: labels stay "5 HOURS" / "WEEK"; label by window_minutes if a plan uses other lengths.
    static func parse(_ raw: Any?, at: Date, now: Date = Date()) -> AccountUsage? {
        guard let rl = raw as? [String: Any] else { return nil }
        var u = AccountUsage(at: at)
        u.plan = rl["plan_type"] as? String ?? ""
        for key in ["primary", "secondary"] {
            guard let w = rl[key] as? [String: Any], let used = (w["used_percent"] as? NSNumber)?.doubleValue,
                  let mins = (w["window_minutes"] as? NSNumber)?.doubleValue else { continue }
            let reset = (w["resets_at"] as? NSNumber)?.doubleValue
            if let reset, reset <= now.timeIntervalSince1970 { continue }   // that window is over: the number no longer holds
            if mins >= 1440 { u.week = used; u.weekReset = reset } else { u.fiveHour = used; u.fiveReset = reset }
        }
        return u.fiveHour == nil && u.week == nil ? nil : u
    }

    private static var cache: (path: String, stamp: Date, usage: AccountUsage?)?

    /// The last numbers in the most recently written session files.
    static func latest(now: Date = Date(), dir: URL = sessions) -> AccountUsage? {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        var files: [(URL, Date)] = []
        if let walk = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys) {
            for case let url as URL in walk where url.pathExtension == "jsonl" {
                if let m = (try? url.resourceValues(forKeys: Set(keys)))?.contentModificationDate { files.append((url, m)) }
            }
        }
        files.sort { $0.1 > $1.1 }
        guard let newest = files.first else { return nil }
        if let c = cache, c.path == newest.0.path, c.stamp == newest.1 { return c.usage }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var found: AccountUsage?
        for (url, _) in files.prefix(5) {
            guard let fh = FileHandle(forReadingAtPath: url.path) else { continue }
            defer { try? fh.close() }
            let size = (try? fh.seekToEnd()) ?? 0
            try? fh.seek(toOffset: size > 400_000 ? size - 400_000 : 0)   // the last replies are at the end
            for line in fh.readDataToEndOfFile().split(separator: UInt8(ascii: "\n")).reversed() {
                guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      let p = o["payload"] as? [String: Any], p["type"] as? String == "token_count",
                      let at = (o["timestamp"] as? String).flatMap(iso.date),
                      let u = parse(p["rate_limits"], at: at, now: now) else { continue }
                found = u
                break
            }
            if found != nil { break }
        }
        cache = (newest.0.path, newest.1, found)
        return found
    }
}

// MARK: - Today's totals across every session

/// Tokens, prompts and sessions since midnight, read from every Codex session file.
/// Reads only the bytes added since the last pass.
final class TodayStats {
    struct Totals: Equatable { var tokens = 0; var output = 0; var prompts = 0; var sessions = 0 }

    private(set) var totals = Totals()
    private var lastRun = -1e9
    private var busy = false
    private let queue = DispatchQueue(label: "codexbuddy.todaystats", qos: .utility)

    // Only touched on `queue`.
    private var dayStart = Date.distantPast
    private var startISO = ""
    private var files: [String: (offset: UInt64, tail: Data)] = [:]
    private struct Tally {
        var replies: [String: (tokens: Int, output: Int)] = [:]   // per API reply, deduped by message id
        var prompts = Set<String>()
        var sessionIds = Set<String>()
    }
    private var tally = Tally()

    func refresh(ifOlderThan age: Double) {
        let now = CACurrentMediaTime()
        guard !busy, now - lastRun >= age else { return }
        busy = true
        lastRun = now
        queue.async { [weak self] in
            guard let self else { return }
            let t = self.scan()
            DispatchQueue.main.async { self.totals = t; self.busy = false }
        }
    }

    private func scan() -> Totals {
        let start = Calendar.current.startOfDay(for: Date())
        if start != dayStart {   // a new day: start over
            dayStart = start
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            startISO = iso.string(from: start)   // session files use the same UTC format, so strings compare in time order
            files = [:]; tally = Tally()
        }
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        if let walk = FileManager.default.enumerator(at: AccountUsage.sessions, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
            for case let url as URL in walk where url.pathExtension == "jsonl" {
                guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
                      let m = v.contentModificationDate, m >= start else { continue }
                read(url)
            }
        }
        var t = Totals()
        for r in tally.replies.values { t.tokens += r.tokens; t.output += r.output }
        t.prompts = tally.prompts.count
        t.sessions = tally.sessionIds.count
        return t
    }

    private func read(_ url: URL) {
        guard let fh = FileHandle(forReadingAtPath: url.path) else { return }
        defer { try? fh.close() }
        var f = files[url.path] ?? (0, Data())
        let size = (try? fh.seekToEnd()) ?? 0
        if size < f.offset { f = (0, Data()) }   // rewritten
        guard size > f.offset else { return }
        try? fh.seek(toOffset: f.offset)
        let new = fh.readDataToEndOfFile()
        f.offset += UInt64(new.count)
        var lines = (f.tail + new).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        f.tail = Data(lines.removeLast())
        files[url.path] = f
        for line in lines where !line.isEmpty { Self.apply(Data(line), since: startISO, to: &tally) }
    }

    /// One usage record per API reply; a turn you started is a prompt (not the automatic review turns).
    private static func apply(_ line: Data, since: String, to y: inout Tally) {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let ts = o["timestamp"] as? String, ts >= since, let p = o["payload"] as? [String: Any] else { return }
        if o["type"] as? String == "token_usage_record", let id = p["response_id"] as? String, let u = p["usage"] as? [String: Any] {
            y.replies[id] = ((u["total_tokens"] as? Int) ?? 0, (u["output_tokens"] as? Int) ?? 0)
            if let sid = p["session_id"] as? String { y.sessionIds.insert(sid) }
        } else if p["type"] as? String == "task_started", let turn = p["turn_id"] as? String,
                  (p["turn_attribution"] as? [String: Any])?["turn_trigger"] as? String != "guardian_review" {
            y.prompts.insert(turn)
        }
    }
}

// MARK: - The stats page

final class StatsView: NSView {
    let model: StatusModel
    let today: TodayStats
    init(model: StatusModel, today: TodayStats) {
        self.model = model
        self.today = today
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
        let (d, l) = model.detailInfo()   // the context chip is the focus session's
        StatsRenderer.draw(c, bounds: bounds, usage: AccountUsage.latest(), details: d, limits: l, today: today.totals)
    }
}

/// A row of label-over-value "chips" with thin dividers, drawn left to right until the room runs out.
struct ChipRow {
    let c: CGContext
    let bounds: CGRect
    var x: CGFloat
    private var first = true
    static let labelFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
    static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)

    init(_ c: CGContext, bounds: CGRect, x: CGFloat) { self.c = c; self.bounds = bounds; self.x = x }

    mutating func chip(_ label: String, _ value: String, gauge pct: Double? = nil, gaugeWidth: CGFloat = 32,
                       joined: Bool = false, dim: Bool = false) {
        let w = DetailsRenderer.width
        let room = bounds.maxX - 4 - x - (first ? 0 : joined ? 14 : 17)
        // Leave a chip out rather than cut its label off (long values may still truncate).
        guard room > (pct == nil ? max(24, min(w(value, Self.valueFont), 60)) : gaugeWidth + 6 + w(value, Self.valueFont)),
              room >= w(label, Self.labelFont) else { return }
        if joined && !first {
            x += 14
        } else if !first {
            c.setFillColor(CGColor(gray: 1, alpha: 0.15))
            c.fill(CGRect(x: x + 8, y: bounds.minY + 5, width: 1, height: bounds.height - 10))
            x += 17
        }
        first = false
        let vx = x + (pct == nil ? 0 : gaugeWidth + 6)
        DetailsRenderer.text(label, Self.labelFont, NSColor(white: 1, alpha: 0.45), at: NSPoint(x: x, y: bounds.minY + 1), maxWidth: room)
        if let pct { DetailsRenderer.gauge(c, x: x, y: bounds.minY + 18, pct: pct, width: gaugeWidth) }
        DetailsRenderer.text(value, Self.valueFont, NSColor(white: 1, alpha: dim ? 0.55 : 1),
                             at: NSPoint(x: vx, y: bounds.minY + 13), maxWidth: room - (vx - x))
        x += min(room, ceil(max(w(label, Self.labelFont), vx - x + w(value, Self.valueFont))))
    }
}

enum StatsRenderer {
    static func draw(_ c: CGContext, bounds: CGRect, usage u: AccountUsage?,
                     details d: SessionDetails?, limits l: Limits?, today t: TodayStats.Totals) {
        var row = ChipRow(c, bounds: bounds, x: bounds.minX + 54)
        let w = DetailsRenderer.width

        // The account's plan as Codex names it, never the account's name.
        if let plan = u?.plan, !plan.isEmpty { row.chip("PLAN", plan.capitalized) }

        // Plan usage: account-wide.
        if let u {
            func limit(_ name: String, _ used: Double, _ reset: Double?, joined: Bool) {
                let label = reset.map { "\(name) ↻\(DetailsRenderer.resetIn($0))" } ?? name, value = "\(Int(used.rounded()))%"
                let bar = max(40, ceil(w(label, ChipRow.labelFont) - w(value, ChipRow.valueFont)) - 6)
                row.chip(label, value, gauge: used / 100, gaugeWidth: bar, joined: joined)
            }
            if let used = u.fiveHour { limit("5 HOURS", used, u.fiveReset, joined: false) }
            if let used = u.week { limit("WEEK", used, u.weekReset, joined: u.fiveHour != nil) }
            let age = Date().timeIntervalSince(u.at)
            if age > Limits.freshFor { row.chip("AS OF", ago(age), joined: true, dim: true) }
        } else {
            row.chip("PLAN USAGE", "nothing yet from Codex", dim: true)
        }

        // The session the bar is about: how full its context is.
        if let d, d.contextTokens > 0 {
            if let limit = l?.contextLimit {
                row.chip("CONTEXT", "\(compactTokens(d.contextTokens))/\(compactTokens(limit))",
                         gauge: Double(d.contextTokens) / Double(limit))
            } else {
                row.chip("CONTEXT", compactTokens(d.contextTokens))
            }
        }

        // Today, every session.
        row.chip("TOKENS TODAY", compactTokens(t.tokens))
        row.chip("PROMPTS", "\(t.prompts)", joined: true)
        row.chip("SESSIONS", "\(t.sessions)", joined: true)
    }

    private static func ago(_ s: Double) -> String {
        let m = Int(s / 60)
        if m < 60 { return "\(m)m ago" }
        if m < 24 * 60 { return "\(m / 60)h ago" }
        return "\(m / 1440)d ago"
    }
}
