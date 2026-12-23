import AppKit

/// End to end: InstantRunner driving a fixture app, and throwaway Chrome and Zen profiles, while another
/// app stays in front, as QuickAsk's popup does: a small window, with the target visible behind it.
/// After each command: the app did it, and the front app and cursor never moved.
///
///   instant-e2e <its own binary> [--chrome <pid>] [--zen <pid>]
///   instant-e2e --fixture | --front     (the apps it starts itself)
@main
struct InstantE2E {
    static var failures = 0
    static func check(_ ok: Bool, _ name: String, _ detail: String = "") {
        print(ok ? "PASS" : "FAIL", name, ok || detail.isEmpty ? "" : "— \(detail)")
        if !ok { failures += 1 }
    }

    @MainActor static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--fixture") || arguments.contains("--front") { InstantFixture.run() }
        guard let original = NSWorkspace.shared.frontmostApplication else { print("No front app"); exit(2) }
        let popup = Process()
        popup.executableURL = URL(fileURLWithPath: arguments[1]); popup.arguments = ["--front"]
        let typed = FileManager.default.temporaryDirectory.appendingPathComponent("quickask-typed-\(UUID().uuidString)")
        popup.environment = ProcessInfo.processInfo.environment.merging(["INSTANT_STATE": typed.path]) { $1 }
        /// You type the next command straight after this one, so your keys must still land in the front window.
        func checkTyping(after name: String, _ pid: pid_t) {
            let before = (try? String(contentsOf: typed, encoding: .utf8)) ?? ""
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { check(false, "\(name): typing afterwards", "\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "nothing") is in front"); return }
            for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)?.post(tap: .cghidEventTap) }
            pause(0.3)
            let after = (try? String(contentsOf: typed, encoding: .utf8)) ?? ""
            check(after.count == before.count + 1, "\(name): your typing still goes to the front window", "“\(before)” → “\(after)”")
        }
        try! popup.run()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: arguments[1]); process.arguments = ["--fixture"]
        // The fixture also writes its state to a file, so this half runs with the screen locked.
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("quickask-instant-\(UUID().uuidString)")
        process.environment = ProcessInfo.processInfo.environment.merging(["INSTANT_STATE": state.path]) { $1 }
        try! process.run()
        pause(1.5)
        guard let user = NSRunningApplication(processIdentifier: popup.processIdentifier) else { print("FAIL no front window"); exit(1) }
        bring(user.processIdentifier)
        guard let app = Target(pid: process.processIdentifier, name: "Fixture", user: user, state: state) else { process.terminate(); print("FAIL no fixture window"); exit(1) }
        app.expect(.zoomIn, "a menu command") { $0.contains("zoom=1 ") }
        app.expect(.nextTab, "a menu command by its longer title") { $0.contains("tab=1 ") }
        app.expect(.back, "a command one submenu down") { $0.contains("back=1 ") }
        app.refuses(.forward, "a disabled command", "isn't available") { $0.contains("forward=0 ") }
        app.refuses(.zoomOut, "a Format menu's Smaller, which edits the document", "isn't available") { $0.contains("smaller=0 ") }
        app.refuses(.newTab, "a command the app doesn't have", "isn't available") { _ in true }
        app.refuses(.reload, "reload outside a browser", "only works in a browser") { $0.contains("reload=0 ") }
        app.expect(.scrollDown, "scrolling the view") { value($0, "y") > 50 && value($0, "y") < 400 }
        app.expect(.scrollBottom, "the end") { value($0, "y") > 4000 }
        app.expect(.scrollTop, "the start") { value($0, "y") == 0 }
        checkTyping(after: "Fixture", user.processIdentifier)
        process.terminate()
        try? FileManager.default.removeItem(at: state)

        for (flag, name) in [("--chrome", "Chrome"), ("--zen", "Zen")] {
            guard let at = arguments.firstIndex(of: flag), let pid = Int32(arguments[at + 1]) else { continue }
            guard let browser = Target(pid: pid, name: name, user: user) else { check(false, "\(name): a window"); continue }
            // In view behind the small front window: a covered browser stops drawing, scrolling included.
            bring(pid); bring(user.processIdentifier)
            browse(browser)
            checkTyping(after: name, user.processIdentifier)
        }
        popup.terminate()
        try? FileManager.default.removeItem(at: typed)
        bring(original.processIdentifier)
        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    @MainActor static func browse(_ app: Target) {
        let start = app.title()
        check(start.contains("y="), "\(app.name): the test page is showing", start)
        guard start.contains("y=") else { return }
        app.expect(.scrollDown, "scrolling") { value($0, "y") > 100 && value($0, "y") <= 1300 }
        app.expect(.scrollUp, "scrolling back") { value($0, "y") == 0 }
        app.expect(.scrollBottom, "the end") { value($0, "e") == 1 }
        app.expect(.scrollTop, "the start") { value($0, "y") == 0 }
        let zoom = value(app.title(), "z")
        app.expect(.zoomIn, "larger") { value($0, "z") > zoom }
        app.expect(.zoomReset, "back to size") { value($0, "z") == zoom }
        app.expect(.zoomOut, "smaller") { value($0, "z") < zoom }
        app.expect(.zoomReset, "back to size again") { value($0, "z") == zoom }
        let loaded = value(app.title(), "l")
        app.expect(.reload, "a fresh load") { $0.contains("y=") && value($0, "l") != loaded }
        // A real click, so the browser counts the new page as history.
        let first = page(app.title())
        BackgroundInput.click(pid: app.window.pid, window: app.window.id, at: CGPoint(x: app.window.bounds.midX, y: app.window.bounds.midY))
        check(app.reaches { page($0) == first + "b" }, "\(app.name): a link opens a second page", app.title())
        app.expect(.back, "the first page") { page($0) == first }
        app.expect(.forward, "the second page") { page($0) == first + "b" }
        app.expect(.nextTab, "the other tab") { !page($0).isEmpty && page($0) != first + "b" }
        app.expect(.previousTab, "the first tab") { page($0) == first + "b" }
        app.expect(.newTab, "a blank tab") { !$0.contains("y=") }
    }

    static func page(_ title: String) -> String { String(title.split(separator: " ").first ?? "") }
    static func value(_ title: String, _ key: String) -> Int {
        title.range(of: "\\b\(key)=-?[0-9]+", options: .regularExpression).flatMap { Int(title[$0].dropFirst(key.count + 1)) } ?? -1
    }
    static func bring(_ pid: pid_t) {
        // An app still launching can take the front back, so it has to hold.
        let deadline = Date().addingTimeInterval(4)
        repeat {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
                AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            }
            pause(0.5)
        } while NSWorkspace.shared.frontmostApplication?.processIdentifier != pid && Date() < deadline
    }
    static func pause(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    @MainActor final class Target {
        let window: ContextWindow, name: String, user: NSRunningApplication, state: URL?
        init?(pid: Int32, name: String, user: NSRunningApplication, state: URL? = nil) {
            let windows = NSScreen.screens.compactMap { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }.flatMap { DisplayContext.windows(on: $0) }
            guard let window = windows.first(where: { $0.pid == pid }) else { return nil }
            self.window = window; self.name = name; self.user = user; self.state = state
        }
        func title() -> String {
            if let state { return (try? String(contentsOf: state, encoding: .utf8)) ?? "" }
            // Through Accessibility: the window list hides names from a binary without Screen Recording.
            func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
                var result: CFTypeRef?
                return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
            }
            let windows = value(AXUIElementCreateApplication(window.pid), kAXWindowsAttribute) as? [AXUIElement] ?? []
            return windows.compactMap { value($0, kAXTitleAttribute) as? String }.first { !$0.isEmpty } ?? ""
        }
        func reaches(_ seconds: Double = 2, _ done: (String) -> Bool) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { if done(title()) { return true }; InstantE2E.pause(0.03) }
            return false
        }
        func expect(_ command: InstantCommand, _ what: String, _ done: (String) -> Bool) {
            let mouse = CGEvent(source: nil)?.location ?? .zero, began = Date()
            var problem = ""
            do { try InstantRunner.run(command, in: window) } catch { problem = error.localizedDescription }
            let took = Int(Date().timeIntervalSince(began) * 1000)
            let ok = reaches(2, done)
            InstantE2E.check(ok && problem.isEmpty, "\(name): \(command.title), \(what) (\(took) ms)", "\(problem) title “\(title())”")
            InstantE2E.pause(0.35)
            untouched(command, mouse, began)
        }
        func refuses(_ command: InstantCommand, _ what: String, _ reason: String, _ unchanged: (String) -> Bool) {
            var problem = ""
            do { try InstantRunner.run(command, in: window) } catch { problem = error.localizedDescription }
            InstantE2E.pause(0.2)
            InstantE2E.check(problem.contains(reason) && unchanged(title()), "\(name): refuses \(what)", "“\(problem)” title “\(title())”")
        }
        func untouched(_ command: InstantCommand, _ mouse: CGPoint, _ began: Date) {
            let front = NSWorkspace.shared.frontmostApplication
            let moved = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved) < Date().timeIntervalSince(began)
            let now = CGEvent(source: nil)?.location ?? .zero
            // Chrome brings itself forward for a new tab, whichever way it is asked.
            if command == .newTab, name == "Chrome" { InstantE2E.bring(user.processIdentifier); return }
            if front?.processIdentifier != user.processIdentifier { InstantE2E.check(false, "  \(name): \(command.title) left your front app alone", front?.localizedName ?? "none") }
            if !moved, now != mouse { InstantE2E.check(false, "  \(name): \(command.title) left your cursor alone", "\(mouse) → \(now)") }
        }
    }
}

/// Menus where apps really keep these commands, one trap, and a tall page. State is the window title.
@MainActor final class InstantFixture: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        guard let path = ProcessInfo.processInfo.environment["INSTANT_STATE"], let field = notification.object as? NSTextField else { return }
        try? field.stringValue.write(toFile: path, atomically: true, encoding: .utf8)
    }
    var window: NSWindow!, scroll: NSScrollView!
    var counts: [String: Int] = [:]
    final class Page: NSView { override var isFlipped: Bool { true } }

    static func run() -> Never {
        let app = NSApplication.shared, fixture = InstantFixture()
        app.setActivationPolicy(.regular); app.delegate = fixture
        withExtendedLifetime(fixture) { app.run() }
        exit(0)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--front") {
            window = NSWindow(contentRect: NSRect(x: 10, y: 10, width: 200, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
            window.title = "Front"
            let field = NSTextField(frame: NSRect(x: 10, y: 15, width: 180, height: 24))
            field.delegate = self; window.contentView?.addSubview(field); window.initialFirstResponder = field
            window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            return
        }
        let bar = NSMenu()
        func menu(_ title: String, in parent: NSMenu, _ items: [(String, String)]) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: ""), menu = NSMenu(title: title)
            for (name, key) in items { let entry = menu.addItem(withTitle: name, action: #selector(count), keyEquivalent: ""); entry.target = self; entry.identifier = .init(key) }
            item.submenu = menu; parent.addItem(item); return menu
        }
        _ = menu("App", in: bar, [("About", "about")])
        let format = menu("Format", in: bar, [])
        _ = menu("Font", in: format, [("Bigger", "bigger"), ("Smaller", "smaller")])
        let view = menu("View", in: bar, [("Zoom In", "zoom"), ("Reload", "reload")])
        _ = menu("Go", in: view, [("Back", "back"), ("Forward", "forward")])
        _ = menu("Window", in: bar, [("Show Next Tab", "tab")])
        NSApp.mainMenu = bar
        window = NSWindow(contentRect: NSRect(x: 240, y: 240, width: 420, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
        scroll = NSScrollView(frame: window.contentLayoutRect)
        scroll.documentView = Page(frame: NSRect(x: 0, y: 0, width: 400, height: 5000))
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(publish), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        window.contentView = scroll
        window.orderFrontRegardless()
        publish()
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool { item.identifier?.rawValue != "forward" }
    @objc func count(_ item: NSMenuItem) { counts[item.identifier!.rawValue, default: 0] += 1; publish() }
    @objc func publish() {
        window.title = "y=\(Int(scroll.contentView.bounds.minY)) " + ["zoom", "tab", "back", "forward", "bigger", "smaller", "reload"].map { "\($0)=\(counts[$0] ?? 0) " }.joined()
        if let path = ProcessInfo.processInfo.environment["INSTANT_STATE"] { try? window.title.write(toFile: path, atomically: true, encoding: .utf8) }
    }
}
