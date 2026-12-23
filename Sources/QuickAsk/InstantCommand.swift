import AppKit
import ApplicationServices

/// "Scroll down", "next tab", "zoom in": a short fixed list run straight in the app behind the popup,
/// with no screen capture, no router and no model.
///
/// Only commands that are harmless when misheard belong here. Nothing on the list closes, quits,
/// deletes, sends, saves or types, and the whole message has to be the command: "scroll down to
/// pricing" is a request for the model.
enum InstantCommand: String, CaseIterable {
    case scrollDown, scrollUp, scrollBottom, scrollTop
    case nextTab, previousTab, newTab
    case back, forward, reload
    case zoomIn, zoomOut, zoomReset

    var title: String {
        switch self {
        case .scrollDown: "Scroll down"
        case .scrollUp: "Scroll up"
        case .scrollBottom: "Scroll to bottom"
        case .scrollTop: "Scroll to top"
        case .nextTab: "Next tab"
        case .previousTab: "Previous tab"
        case .newTab: "New tab"
        case .back: "Back"
        case .forward: "Forward"
        case .reload: "Reload"
        case .zoomIn: "Zoom in"
        case .zoomOut: "Zoom out"
        case .zoomReset: "Actual size"
        }
    }

    // MARK: Matching

    private static let phrases: [InstantCommand: [String]] = [
        .scrollDown: ["scroll down", "scroll down more", "scroll down a bit", "page down"],
        .scrollUp: ["scroll up", "scroll up more", "scroll up a bit", "page up"],
        .scrollBottom: ["scroll to bottom", "scroll to the bottom", "scroll all the way down", "go to the bottom", "bottom of the page"],
        .scrollTop: ["scroll to top", "scroll to the top", "scroll all the way up", "go to the top", "top of the page", "back to the top"],
        .nextTab: ["next tab", "go to the next tab", "go to next tab", "switch to the next tab"],
        .previousTab: ["previous tab", "go to the previous tab", "go to previous tab", "switch to the previous tab"],
        .newTab: ["new tab", "open a new tab", "open new tab"],
        .back: ["go back", "go back a page", "back a page", "previous page"],
        .forward: ["go forward", "go forward a page", "forward a page"],
        .reload: ["reload", "refresh", "reload the page", "refresh the page", "reload page", "refresh page", "reload this page", "refresh this page", "reload the tab", "refresh the tab"],
        .zoomIn: ["zoom in", "zoom in more", "zoom in a bit"],
        .zoomOut: ["zoom out", "zoom out more", "zoom out a bit"],
        .zoomReset: ["reset zoom", "reset the zoom", "actual size", "zoom to actual size"],
    ]
    private static let byPhrase = Dictionary(uniqueKeysWithValues: phrases.flatMap { command, list in list.map { ($0, command) } })
    private static let polite: [[String]] = [["can", "you"], ["could", "you"], ["please"], ["ok"], ["okay"], ["um"], ["uh"], ["now"]]

    /// The command a whole message is, case, punctuation and politeness aside; nil for anything else.
    /// A question mark keeps it a question unless it was asked as a favour ("can you scroll down?").
    static func match(_ text: String) -> InstantCommand? {
        guard text.count <= 60, !text.contains("\n") else { return nil }
        var words = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        var favour = false
        while let lead = polite.first(where: { words.starts(with: $0) }) { favour = favour || lead.count == 2; words.removeFirst(lead.count) }
        while let last = words.last, last == "please" || last == "now" { words.removeLast() }
        if text.contains("?"), !favour { return nil }
        return byPhrase[words.joined(separator: " ")]
    }

    /// Whether a message may run as an instant command. With Control app on, always: you have handed
    /// this app over. Without it, only when the setting allows it, and only where the words can't mean
    /// the conversation ("go back" three replies in is about the chat).
    struct Permission {
        var setting = false
        var control = false
        var choice: ContextChoice = .auto
        var attachments = 0
        var emptyChat = true
        /// The chat runs in a folder (`!cd`).
        var inFolder = false
        var bundleID: String?

        var allowed: Bool {
            guard attachments == 0, choice != .general, choice != .personal else { return false }
            // iPhone Mirroring scrolls only with the pointer over it (DesktopMCPServer.systemScroll), so it stays with the model's tools.
            if bundleID == DesktopMCPServer.mirroringBundle { return false }
            return control || (setting && !inFolder && emptyChat)
        }
    }

    // MARK: What it does in an app

    /// The app's own menu command, by title (DesktopMCPServer.menuTitle form), best first. Empty: not a menu command.
    var menuTitles: [String] {
        switch self {
        case .scrollDown, .scrollUp, .scrollBottom, .scrollTop: []
        case .nextTab: ["show next tab", "next tab", "select next tab"]
        case .previousTab: ["show previous tab", "previous tab", "select previous tab"]
        case .newTab: ["new tab"]
        case .back: ["back", "go back"]
        case .forward: ["forward", "go forward"]
        case .reload: ["reload", "refresh", "reload page", "reload this page", "refresh page"]
        case .zoomIn: ["zoom in", "increase font size", "make text bigger", "bigger"]
        case .zoomOut: ["zoom out", "decrease font size", "make text smaller", "smaller"]
        case .zoomReset: ["actual size", "zoom to actual size", "reset zoom", "reset font size", "default font size", "make text normal size"]
        }
    }

    /// Menus never searched: their "Bigger" changes the document, not the view.
    static let skippedMenus: Set<String> = ["apple", "edit", "format", "font", "services"]

    /// Browsers that share the usual shortcuts. Arc and Vivaldi remap some, so they go by menu only.
    static let firefoxFamily: Set<String> = ["app.zen-browser.zen", "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly"]
    static let standardBrowsers = firefoxFamily.union(["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome", "com.google.Chrome.canary", "org.chromium.Chromium",
                                                       "com.microsoft.edgemac", "com.brave.Browser", "com.ardia.browser"])
    static let browsers = standardBrowsers.union(["com.vivaldi.Vivaldi", "company.thebrowser.Browser"])

    /// The shortcut, for an app whose menus don't list the command (Zen has no Next Tab) or show it as
    /// disabled while another app is in front (Chrome, 2026-12-23). The app checks it again on arrival.
    func chord(in bundleID: String) -> String? {
        if self == .newTab, bundleID == "com.apple.Terminal" { return "command+t" }
        guard Self.standardBrowsers.contains(bundleID) else { return nil }
        switch self {
        // One wheel event moves Firefox a page at most, however far it asks.
        case .scrollBottom: return Self.firefoxFamily.contains(bundleID) ? "command+down" : nil
        case .scrollTop: return Self.firefoxFamily.contains(bundleID) ? "command+up" : nil
        case .nextTab: return "command+shift+]"
        case .previousTab: return "command+shift+["
        case .newTab: return "command+t"
        case .zoomIn: return "command+="
        case .zoomOut: return "command+-"
        case .zoomReset: return "command+0"
        case .back: return "command+["
        case .forward: return "command+]"
        case .reload: return "command+r"
        default: return nil
        }
    }

    /// Pixels to scroll in a window this tall, positive for down. Most of a screenful, so the last lines stay in view.
    func scrollDistance(windowHeight: CGFloat) -> Int32? {
        let step = Int32(max(120, min(1200, windowHeight * 0.7)))
        switch self {
        case .scrollDown: return step
        case .scrollUp: return -step
        case .scrollBottom: return Self.wholePage
        case .scrollTop: return -Self.wholePage
        default: return nil
        }
    }
    static let wholePage: Int32 = 1_000_000
}

/// Carries one out in the background: your cursor, front app and window order stay as they are. The one
/// exception is Chrome's own: it comes forward for a new tab, by menu or shortcut.
/// The guards are the control tools' own where they apply; there is no lease because nothing outlives the call.
enum InstantRunner {
    static func run(_ command: InstantCommand, in window: ContextWindow) throws {
        guard AXIsProcessTrusted() else {
            throw ProviderRunError(message: "Instant commands need Accessibility. Enable QuickAsk under System Settings → Privacy & Security → Accessibility.")
        }
        guard let app = NSRunningApplication(processIdentifier: window.pid), !app.isTerminated, app.bundleIdentifier == window.bundleID else {
            throw ProviderRunError(message: "\(window.appName) closed or restarted.")
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if DesktopMCPServer.userTookOver(targetIsFront: front == window.pid, idleSeconds: DesktopMCPServer.userIdleSeconds()) {
            throw ProviderRunError(message: "You're working in \(window.appName) right now. Try again in a moment.")
        }
        // A reload in an app that isn't a browser can throw away what you typed there.
        if command == .reload, !InstantCommand.browsers.contains(window.bundleID) {
            throw ProviderRunError(message: "Reload only works in a browser.")
        }
        let unavailable = ProviderRunError(message: "\(command.title) isn't available in \(window.appName).")

        if command.chord(in: window.bundleID) == nil, let distance = command.scrollDistance(windowHeight: window.bounds.height) {
            guard BackgroundInput.available else { throw unavailable }
            BackgroundInput.scroll(pid: window.pid, window: window.id, at: CGPoint(x: window.bounds.midX, y: window.bounds.midY), dx: 0, dy: distance)
            return
        }

        let root = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(root, 1)
        // Menu commands and keys go to the app's key window; make that the one you were looking at.
        if let focused = attribute(root, kAXFocusedWindowAttribute), frame(focused as! AXUIElement) != window.bounds {
            BackgroundInput.focus(pid: window.pid, window: window.id)
        }
        let item = menuItem(command, root: root)
        func enabled() -> Bool { item.map { attribute($0, kAXEnabledAttribute) as? Bool != false } ?? false }
        if item != nil, !enabled(), InstantCommand.browsers.contains(window.bundleID), BackgroundInput.available {
            BackgroundInput.wake(pid: window.pid, window: window.id)
            let deadline = Date().addingTimeInterval(0.25)
            while !enabled(), Date() < deadline { usleep(15_000) }
        }
        if let item, enabled() {
            AXUIElementSetMessagingTimeout(item, 1)
            // cannotComplete: sent, but the app answered late. It may have run, so never send it twice.
            let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
            guard result == .success || result == .cannotComplete else { throw unavailable }
            return
        }
        guard BackgroundInput.available, let chord = command.chord(in: window.bundleID) else { throw unavailable }
        let (code, flags) = try DesktopMCPServer.parseKey(chord)
        guard !DesktopMCPServer.endsSession(code: code, flags: flags) else { throw unavailable }
        BackgroundInput.key(pid: window.pid, window: window.id, code: code, flags: flags)
    }

    /// The menu command, one submenu deep at most (Zen keeps zoom under View › Zoom).
    private static func menuItem(_ command: InstantCommand, root: AXUIElement) -> AXUIElement? {
        guard !command.menuTitles.isEmpty, let bar = attribute(root, kAXMenuBarAttribute) else { return nil }
        var found: [(rank: Int, item: AXUIElement)] = []
        func collect(_ menu: AXUIElement, depth: Int) {
            for item in children(menu) {
                if let submenu = children(item).first {
                    if depth == 0, !InstantCommand.skippedMenus.contains(title(item)) { collect(submenu, depth: 1) }
                } else if let rank = command.menuTitles.firstIndex(of: title(item)) { found.append((rank, item)) }
            }
        }
        for menu in children(bar as! AXUIElement) where !InstantCommand.skippedMenus.contains(title(menu)) {
            if let items = children(menu).first { collect(items, depth: 0) }
        }
        return found.min { $0.rank < $1.rank }?.item
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    private static func children(_ element: AXUIElement) -> [AXUIElement] { attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    private static func title(_ element: AXUIElement) -> String { DesktopMCPServer.menuTitle(attribute(element, kAXTitleAttribute) as? String ?? "") }
    private static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute), let size = attribute(element, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero, dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }
}
