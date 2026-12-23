import Foundation

@MainActor func verifyInstantCommands(preferences: UserDefaults, check: (Bool, String) -> Void) async {
    func matches(_ text: String, _ command: InstantCommand?) { check(InstantCommand.match(text) == command, "Instant: “\(text)” → \(command?.rawValue ?? "the model")") }
    // Said, typed, transcribed.
    matches("scroll down", .scrollDown); matches("Scroll down.", .scrollDown); matches("Um, scroll down please", .scrollDown)
    matches("can you scroll down?", .scrollDown); matches("Next tab!", .nextTab); matches("ok go back", .back)
    matches("refresh the page", .reload); matches("zoom in", .zoomIn); matches("Actual size", .zoomReset); matches("scroll to the bottom", .scrollBottom)
    // A command inside a request is a request.
    for text in ["scroll down to pricing", "scroll down and click buy", "reload the config", "go back to the first draft", "next tab?", "how do I open a new tab",
                 "zoom in on the chart", "refresh my memory", "what does scroll down do", "don't scroll down", "scroll", "down", "back", "", "scroll down\nzoom in"] { matches(text, nil) }
    // Nothing that loses work, however it is put.
    for text in ["close tab", "close the window", "quit", "delete", "delete this", "send", "send it", "save", "empty trash", "undo", "stop", "press return"] { matches(text, nil) }
    check(HarnessEval.cases.allSatisfy { InstantCommand.match($0.text) == nil }, "Instant: no request in the harness eval is taken for a command")
    for command in InstantCommand.allCases {
        for bundle in InstantCommand.browsers.union(["com.apple.Terminal", "com.apple.finder"]) {
            guard let chord = command.chord(in: bundle) else { continue }
            let key = try? DesktopMCPServer.parseKey(chord)
            check(key.map { !DesktopMCPServer.endsSession(code: $0.0, flags: $0.1) && $0.0 != 13 } == true, "Instant: \(chord) in \(bundle) is a real shortcut that closes nothing")
        }
        check(!command.menuTitles.contains { title in ["close", "quit", "delete", "send", "save", "trash", "remove", "clear"].contains { title.contains($0) } }, "Instant: \(command.rawValue) presses no harmful menu item")
        check(command.scrollDistance(windowHeight: 800) != nil || !command.menuTitles.isEmpty, "Instant: \(command.rawValue) does something")
    }

    func allowed(_ change: (inout InstantCommand.Permission) -> Void) -> Bool { var p = InstantCommand.Permission(); change(&p); return p.allowed }
    check(!allowed { _ in }, "Instant: off by default")
    check(allowed { $0.setting = true }, "Instant: the setting allows them in an empty chat")
    check(!allowed { $0.setting = true; $0.emptyChat = false }, "Instant: mid-chat, the words are about the chat")
    check(allowed { $0.control = true; $0.emptyChat = false }, "Instant: Control app allows them anywhere")
    check(!allowed { $0.setting = true; $0.inFolder = true }, "Instant: a chat in a folder keeps them")
    check(!allowed { $0.setting = true; $0.control = true; $0.attachments = 1 }, "Instant: never with an image attached")
    check(!allowed { $0.setting = true; $0.choice = .general } && !allowed { $0.setting = true; $0.choice = .personal }, "Instant: General chat and My setup have no app")
    check(!allowed { $0.setting = true; $0.control = true; $0.bundleID = DesktopMCPServer.mirroringBundle }, "Instant: iPhone Mirroring stays with the control tools")

    // Through AppModel, with nothing driven.
    final class Log: @unchecked Sendable { var ran: [String] = []; var fail = false }
    let log = Log()
    let model = AppModel(preferences: preferences)
    check(!model.instantCommands, "Instant: the setting starts off")
    model.runInstant = { command, window in
        log.ran.append("\(command.rawValue)@\(window.appName)")
        if log.fail { throw ProviderRunError(message: "Next tab isn't available in Zen.") }
    }
    model.candidateWindow = ContextWindow(id: 2, pid: 102, bundleID: "app.zen-browser.zen", appName: "Zen", title: "", bounds: .zero)
    func settle() async { for _ in 0..<200 where model.busy { try? await Task.sleep(nanoseconds: 5_000_000) } }
    check(!model.isInstant("scroll down"), "Instant: with the setting off, voice waits its full second")
    model.instantCommands = true
    check(model.isInstant("Scroll down.") && !model.isInstant("scroll down to"), "Instant: with it on, voice may send a whole command early")
    model.draft = "Scroll down."
    model.send()
    check(model.busy && model.draft.isEmpty, "Instant: it leaves the box at once")
    await settle()
    check(log.ran == ["scrollDown@Zen"] && model.messages.isEmpty && model.status == "Scroll down · Zen" && model.instantsDone == 1, "Instant: it runs once, says so, and leaves no message")
    log.fail = true; model.draft = "next tab"; model.send(); await settle()
    check(model.status == "Next tab isn't available in Zen." && model.messages.isEmpty && model.error == nil && model.instantsDone == 2, "Instant: a refusal is reported, not sent to a model")
    model.candidateWindow = nil; model.draft = "zoom in"; model.send()
    check(!model.busy && log.ran.count == 2 && model.status == "No app window here to control.", "Instant: with no window, it says so")
    check(AppModel(preferences: preferences).instantCommands, "Instant: the setting is remembered")
    model.instantCommands = false

    // The pause that ends an utterance.
    let gate = SpeechGate()
    for _ in 0..<4 { gate.update(rms: 0.001); usleep(110_000) }
    gate.update(rms: 0.001)
    check(gate.quiet == 0, "Voice: silence before speech isn't a pause")
    gate.update(rms: 0.2); gate.update(rms: 0.2)
    check(gate.started && gate.quiet == 0, "Voice: no pause while talking")
    gate.update(rms: 0.001); usleep(350_000); gate.update(rms: 0.001)
    check(gate.quiet >= SpeechGate.silenceAfterCommand && !gate.ended, "Voice: a command's short pause comes before the end of an utterance")
}
