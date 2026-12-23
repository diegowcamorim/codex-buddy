import Cocoa

// MARK: - Slash commands (the Touch Bar's "/" page)

struct SlashCommand: Equatable {
    enum Kind { case builtin, user }
    let name: String      // without the leading "/", e.g. "compact"
    let kind: Kind
}

enum CommandCatalog {
    /// Codex's own commands, most useful first.
    private static let builtins = [
        "compact", "new", "status", "usage", "model", "review", "diff", "resume", "plan", "fork", "init", "mention",
        "skills", "mcp", "hooks", "permissions", "fast", "goal", "copy", "export", "rename", "clear", "theme",
        "statusline", "feedback", "logout", "exit"]
    private static let coreCount = 8

    /// Everything you can type after "/": the main built-ins, your prompts in ~/.codex/prompts
    /// (typed as /prompts:<name>), then the other built-ins. Skills are called with $name, so they aren't listed.
    static func load() -> [SlashCommand] {
        var out: [SlashCommand] = []
        var seen = Set<String>()
        func add(_ name: String, _ kind: SlashCommand.Kind) {
            let n = String(name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || "-_:.".unicodeScalars.contains($0) })
            guard !n.isEmpty, seen.insert(n).inserted else { return }
            out.append(SlashCommand(name: n, kind: kind))
        }
        builtins.prefix(coreCount).forEach { add($0, .builtin) }
        let prompts = (try? FileManager.default.contentsOfDirectory(atPath: codexHome.appendingPathComponent("prompts").path)) ?? []
        prompts.filter { $0.hasSuffix(".md") }.sorted().forEach { add("prompts:\($0.dropLast(3))", .user) }
        builtins.dropFirst(coreCount).forEach { add($0, .builtin) }
        return out
    }
}

// MARK: - Typing into the app running Codex

enum KeyTyper {
    /// Posting keystrokes needs the Accessibility permission (Privacy & Security → Accessibility).
    static var allowed: Bool { CGPreflightPostEventAccess() }
    /// Shows macOS's own "allow in System Settings" prompt (once; after that it's up to the user).
    static func requestAccess() { _ = CGRequestPostEventAccess() }

    /// Types `text` into the frontmost app, then presses Return if asked.
    static func type(_ text: String, pressReturn: Bool, done: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let src = CGEventSource(stateID: .hidSystemState)
            func post(key: CGKeyCode, unit: UniChar?) {
                for down in [true, false] {
                    guard let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down) else { continue }
                    e.flags = []
                    if var u = unit { e.keyboardSetUnicodeString(stringLength: 1, unicodeString: &u) }
                    e.post(tap: .cghidEventTap)
                }
            }
            for unit in text.utf16 {
                post(key: 0, unit: unit)
                usleep(8_000)
            }
            if pressReturn {
                usleep(120_000)   // let Codex's "/" menu catch up first
                post(key: 36, unit: nil)
            }
            DispatchQueue.main.async(execute: done)
        }
    }
}

// MARK: - The "/" page: a scrollable row of commands

final class CommandsPage: NSView, NSScrubberDataSource, NSScrubberFlowLayoutDelegate {
    private let scrubber = NSScrubber()
    private let toastBox = NSView()
    private let toastLabel = NSTextField(labelWithString: "")
    private var toastToken = 0
    private(set) var commands: [SlashCommand] = []
    var onPick: ((SlashCommand) -> Void)?
    private static let itemId = NSUserInterfaceItemIdentifier("command")

    override init(frame: NSRect) {
        super.init(frame: frame)
        scrubber.translatesAutoresizingMaskIntoConstraints = false
        scrubber.dataSource = self
        scrubber.delegate = self
        scrubber.mode = .free
        scrubber.isContinuous = false              // sliding a finger scrolls; it never picks a command
        scrubber.selectionBackgroundStyle = .roundedBackground
        scrubber.showsAdditionalContentIndicators = true
        let layout = NSScrubberFlowLayout()
        layout.itemSpacing = 6
        scrubber.scrubberLayout = layout
        scrubber.register(CommandItemView.self, forItemIdentifier: Self.itemId)
        addSubview(scrubber)

        toastBox.translatesAutoresizingMaskIntoConstraints = false
        toastBox.wantsLayer = true
        toastBox.layer?.backgroundColor = NSColor.black.cgColor
        toastBox.isHidden = true
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        toastLabel.font = .systemFont(ofSize: 13, weight: .medium)
        toastLabel.textColor = .white
        toastLabel.alignment = .center
        toastLabel.lineBreakMode = .byTruncatingTail
        toastBox.addSubview(toastLabel)
        addSubview(toastBox)

        NSLayoutConstraint.activate([
            scrubber.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrubber.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrubber.topAnchor.constraint(equalTo: topAnchor),
            scrubber.bottomAnchor.constraint(equalTo: bottomAnchor),
            toastBox.leadingAnchor.constraint(equalTo: leadingAnchor),
            toastBox.trailingAnchor.constraint(equalTo: trailingAnchor),
            toastBox.topAnchor.constraint(equalTo: topAnchor),
            toastBox.bottomAnchor.constraint(equalTo: bottomAnchor),
            toastLabel.leadingAnchor.constraint(equalTo: toastBox.leadingAnchor, constant: 8),
            toastLabel.trailingAnchor.constraint(equalTo: toastBox.trailingAnchor, constant: -8),
            toastLabel.centerYAnchor.constraint(equalTo: toastBox.centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func setCommands(_ list: [SlashCommand]) {
        guard list != commands else { return }
        commands = list
        scrubber.reloadData()
        scrubber.scrollItem(at: 0, to: .leading)
    }

    /// A short message over the row (what was typed, or why it couldn't be).
    func toast(_ message: String, seconds: Double = 2.2) {
        toastToken += 1
        let token = toastToken
        toastLabel.stringValue = message
        toastBox.isHidden = false
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.toastToken == token else { return }
            self.toastBox.isHidden = true
        }
    }

    func numberOfItems(for scrubber: NSScrubber) -> Int { commands.count }

    func scrubber(_ scrubber: NSScrubber, viewForItemAt index: Int) -> NSScrubberItemView {
        let v = scrubber.makeItem(withIdentifier: Self.itemId, owner: nil) as? CommandItemView ?? CommandItemView()
        v.command = commands[index]
        return v
    }

    func scrubber(_ scrubber: NSScrubber, layout: NSScrubberFlowLayout, sizeForItemAt index: Int) -> NSSize {
        NSSize(width: ceil(CommandItemView.width(of: commands[index])), height: 30)
    }

    func scrubber(_ scrubber: NSScrubber, didSelectItemAt index: Int) {
        guard commands.indices.contains(index) else { return }
        onPick?(commands[index])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { scrubber.selectedIndex = -1 }   // so the same one can be tapped again
    }
}

final class CommandItemView: NSScrubberItemView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // clickable in the island
    var command: SlashCommand? { didSet { needsDisplay = true } }
    private static let font = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let padding: CGFloat = 12

    static func width(of c: SlashCommand) -> CGFloat {
        NSAttributedString(string: "/" + c.name, attributes: [.font: font]).size().width + padding * 2
    }

    private static func color(_ k: SlashCommand.Kind) -> NSColor {
        switch k {
        case .builtin: return .white
        case .user: return NSColor(srgbRed: 0.62, green: 0.64, blue: 1, alpha: 1)   // the logo's blue, lightened
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cmd = command else { return }
        let box = bounds.insetBy(dx: 0, dy: 0)
        NSColor(white: 1, alpha: 0.14).setFill()
        NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
        let s = NSMutableAttributedString(string: "/", attributes: [.font: Self.font, .foregroundColor: NSColor(white: 1, alpha: 0.45)])
        s.append(NSAttributedString(string: cmd.name, attributes: [.font: Self.font, .foregroundColor: Self.color(cmd.kind)]))
        let sz = s.size()
        s.draw(at: NSPoint(x: box.minX + Self.padding, y: box.midY - sz.height / 2))
    }
}
