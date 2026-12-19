import ApplicationServices
import XCTest
@testable import ComputerUseCore

// Everything that can be checked without the Accessibility permission or a real app window.

final class TreeTextTests: XCTestCase {
    func testRoleNames() {
        XCTAssertEqual(roleName("AXButton", nil), "button")
        XCTAssertEqual(roleName("AXTextField", "AXSearchField"), "search field")
        XCTAssertEqual(roleName("AXRulerMarker", nil), "ruler marker")
    }
    func testActionNames() {
        XCTAssertEqual(prettyAction("AXShowMenu"), "Show Menu")
        XCTAssertEqual(prettyAction("Name:Copy Link\nTarget:0x0\nSelector:(null)"), "Copy Link")
    }
    func testOneLine() {
        XCTAssertEqual(oneLine("a\nb\tc"), "a\\nb c")
        XCTAssertEqual(oneLine(String(repeating: "x", count: 10), 4), "xxxx…")
    }
    func testRemovedRanges() {
        XCTAssertEqual(ranges([1, 2, 3, 7, 9, 10]), "1-3, 7, 9-10")
        XCTAssertEqual(ranges([4]), "4")
        XCTAssertEqual(ranges([]), "")
    }
}

final class KeyTests: XCTestCase {
    func testNamedKeysAndModifiers() throws {
        let (code, flags) = try parseKey("super+Return")
        XCTAssertEqual(code, 36)
        XCTAssertEqual(flags, .maskCommand)
        let (tab, shift) = try parseKey("shift+Tab")
        XCTAssertEqual(tab, 48)
        XCTAssertEqual(shift, .maskShift)
        XCTAssertEqual(try parseKey("KP_0").0, 82)
    }
    func testInvalidKeys() {
        XCTAssertThrowsError(try parseKey("hyper+a"))
        XCTAssertThrowsError(try parseKey("NotAKey"))
        XCTAssertThrowsError(try parseKey(""))
    }
}

final class KeyScriptTests: XCTestCase {
    // Runs a script with a recording sink and a virtual clock instead of real events and sleeps.
    struct Run { var events: [KeyEventSpec] = []; var slept = 0.0; var released: [String] = [] }
    func run(_ steps: [String], repeats: KeyRepeat? = nil, failAt: Int? = nil, failOnEvent: Int? = nil) throws -> Run {
        var r = Run()
        let script = try parseKeyScript(steps)
        r.released = try runKeyScript(script, repeats: repeats,
            check: { step in if step == failAt { throw Failure("The app is no longer in front.") } },
            emit: { e in
                if let n = failOnEvent, r.events.count == n { r.events.append(e); throw Failure("Post failed.") }
                r.events.append(e)
            },
            sleep: { r.slept += $0 })
        return r
    }
    func summary(_ events: [KeyEventSpec]) -> [String] {
        events.map { "\($0.down ? "down" : "up") \($0.code) \($0.flags.rawValue & 0xFF0000)\($0.isRepeat ? " repeat" : "")\($0.modifier ? " mod" : "")" }
    }
    let shift = CGEventFlags.maskShift.rawValue, ctrl = CGEventFlags.maskControl.rawValue

    func testParsesXdotoolWords() throws {
        let s = try parseKeyScript(["keydown shift", "sleep 0.3", "key Tab", "keyup shift", "key super+Return"])
        XCTAssertEqual(s.count, 5)
        XCTAssertEqual(s[1], .sleep(0.3))
        guard case .down(let k) = s[0] else { return XCTFail() }
        XCTAssertEqual(k.code, 56)
        XCTAssertEqual(k.modifier, .maskShift)
        guard case .tap(let r) = s[4] else { return XCTFail() }
        XCTAssertEqual(r.code, 36)
        XCTAssertEqual(r.flags, .maskCommand)
    }
    func testRejectsBadScripts() {
        XCTAssertThrowsError(try parseKeyScript([]), "empty")
        XCTAssertThrowsError(try parseKeyScript(["hold shift"]), "unknown word")
        XCTAssertThrowsError(try parseKeyScript(["keyup shift"]), "up before down")
        XCTAssertThrowsError(try parseKeyScript(["keydown Tab", "keydown Tab"]), "down twice")
        XCTAssertThrowsError(try parseKeyScript(["keydown shift+Tab"]), "keydown takes one key")
        XCTAssertThrowsError(try parseKeyScript(["sleep -1"]))
        XCTAssertThrowsError(try parseKeyScript(["sleep abc"]))
        XCTAssertThrowsError(try parseKeyScript(["sleep 6", "sleep 4.5"]), "over the time cap")
        XCTAssertThrowsError(try parseKeyScript(Array(repeating: "key Tab", count: KEY_SCRIPT_MAX_STEPS + 1)), "too many steps")
        XCTAssertNoThrow(try parseKeyScript(["sleep 6", "sleep 4"]))
        do { _ = try parseKeyScript(["key Tab", "keyup Tab"]) } catch let f as Failure {
            XCTAssertTrue(f.message.hasPrefix("Step 2"), f.message)
        } catch { XCTFail() }
    }
    func testModifierFlagsFollowHeldKeys() throws {
        // Shift held across two keys: flagsChanged for Shift, both keys carry Shift, the release drops it.
        let r = try run(["keydown shift", "key Tab", "keydown ctrl", "key Left", "keyup ctrl", "keyup shift"])
        XCTAssertEqual(summary(r.events), [
            "down 56 \(shift) mod", "down 48 \(shift)", "up 48 \(shift)",
            "down 59 \(shift | ctrl) mod", "down 123 \(shift | ctrl)", "up 123 \(shift | ctrl)",
            "up 59 \(shift) mod", "up 56 0 mod"])
        XCTAssertEqual(r.released, [])
    }
    func testKeysStillDownAreReleasedAtTheEnd() throws {
        let r = try run(["keydown shift", "keydown Tab", "sleep 0.5"])
        XCTAssertEqual(summary(r.events.suffix(2)), ["up 48 \(shift)", "up 56 0 mod"], "released in reverse order")
        XCTAssertEqual(r.released, ["Tab", "shift"])
    }
    func testFailurePartwayReleasesEverything() {
        var events: [KeyEventSpec] = []
        XCTAssertThrowsError(try runKeyScript(try parseKeyScript(["keydown shift", "keydown Tab", "sleep 0.2", "keyup Tab", "keyup shift"]),
            check: { if $0 == 4 { throw Failure("The app is no longer in front.") } }, emit: { events.append($0) }, sleep: { _ in })) { error in
            let message = (error as? Failure)?.message ?? ""
            XCTAssertTrue(message.contains("step 4"), message)
            XCTAssertTrue(message.contains("Released Tab, shift"), message)
        }
        XCTAssertEqual(summary(events), ["down 56 \(shift) mod", "down 48 \(shift)", "up 48 \(shift)", "up 56 0 mod"])
    }
    func testAFailedPostStillReleasesTheRest() {
        var events: [KeyEventSpec] = []
        XCTAssertThrowsError(try runKeyScript(try parseKeyScript(["keydown shift", "keydown Tab", "key Left"]),
            emit: { e in events.append(e); if events.count == 3 { throw Failure("Post failed.") } }, sleep: { _ in }))
        XCTAssertEqual(summary(events.suffix(2)), ["up 48 \(shift)", "up 56 0 mod"])
    }
    func testAFailedReleaseStillReleasesTheOthers() throws {
        var events: [KeyEventSpec] = []
        let released = try runKeyScript(try parseKeyScript(["keydown shift", "keydown Tab", "keydown Left"]),
            emit: { e in events.append(e); if !e.down && e.code == 123 { throw Failure("Post failed.") } }, sleep: { _ in })
        XCTAssertEqual(summary(events.suffix(2)), ["up 48 \(shift)", "up 56 0 mod"])
        XCTAssertEqual(released, ["Left", "Tab", "shift"])
    }
    func testKeyRequests() throws {
        XCTAssertEqual(try keyRequest(["key": "Return", "steps": NSNull(), "foreground": NSNull()]), .key("Return", hold: 0), "null is absent")
        XCTAssertEqual(try keyRequest(["key": "a", "duration": 1.5]), .key("a", hold: 1.5))
        XCTAssertEqual(try keyRequest(["key": NSNull(), "steps": ["key a"], "auto_repeat": true]), .script(["key a"], foreground: false, autoRepeat: true))
        XCTAssertThrowsError(try keyRequest(["key": "a", "steps": ["key a"]]))
        XCTAssertThrowsError(try keyRequest(["steps": ["key a"], "duration": 1]))
        XCTAssertThrowsError(try keyRequest(["key": "a", "foreground": true]))
        XCTAssertThrowsError(try keyRequest([:]))
    }
    func testHardwareScriptsRefuseCommandAndControl() throws {
        XCTAssertNoThrow(try checkHardwareScript(try parseKeyScript(["keydown shift", "keydown Tab", "sleep 1", "keyup Tab", "keyup shift"])))
        XCTAssertThrowsError(try checkHardwareScript(try parseKeyScript(["key super+space"])))
        XCTAssertThrowsError(try checkHardwareScript(try parseKeyScript(["keydown cmd", "key Tab", "keyup cmd"])))
        XCTAssertThrowsError(try checkHardwareScript(try parseKeyScript(["keydown ctrl", "keyup ctrl"])))
    }
    func testDeviceBitsFollowModifiers() {
        let e = keyboardEvent(KeyEventSpec(code: 48, down: true, flags: [.maskShift, .maskCommand], modifier: false), hid: false)!
        XCTAssertEqual(e.flags.rawValue & 0xFF, 0x0A)
        XCTAssertTrue(e.flags.contains([.maskShift, .maskCommand]))
    }
    func testAutoRepeatWhileHeld() throws {
        // Delay 0.5, interval 0.1: a key held 0.8 s repeats at 0.5, 0.6, 0.7, 0.8; modifiers never repeat.
        let r = try run(["keydown shift", "keydown Tab", "sleep 0.8", "keyup Tab", "keyup shift"], repeats: KeyRepeat(delay: 0.5, interval: 0.1))
        XCTAssertEqual(r.events.filter(\.isRepeat).count, 4)
        XCTAssertTrue(r.events.filter(\.isRepeat).allSatisfy { $0.code == 48 && $0.down && $0.flags == .maskShift })
        XCTAssertEqual(r.slept, 0.8, accuracy: 1e-9)
        XCTAssertEqual(try run(["keydown Tab", "sleep 0.8", "keyup Tab"]).events.filter(\.isRepeat).count, 0, "off unless asked")
    }
    func testRepeatFollowsTheLastKeyDown() throws {
        // Like a keyboard: B down while A is held repeats B; releasing B stops repeats (A does not resume).
        let r = try run(["keydown Tab", "sleep 0.6", "keydown Left", "sleep 0.6", "keyup Left", "sleep 0.6", "keyup Tab"], repeats: KeyRepeat(delay: 0.5, interval: 0.1))
        XCTAssertEqual(summary(r.events.filter(\.isRepeat)), ["down 48 0 repeat", "down 48 0 repeat", "down 123 0 repeat", "down 123 0 repeat"])
    }
}

final class PolicyTests: XCTestCase {
    var folder: URL!
    override func setUp() { folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testAccessRules() {
        let saved = ["com.apple.TextEdit": Decision(name: "TextEdit", allowed: true, at: Date()),
                     "com.apple.Notes": Decision(name: "Notes", allowed: false, at: Date())]
        XCTAssertEqual(access("com.1password.1password", saved: [:], session: [], mode: .allowAll), .blocked)
        XCTAssertEqual(access("not a bundle id", saved: [:], session: [], mode: .allowAll), .blocked)
        XCTAssertEqual(access("com.apple.TextEdit", saved: saved, session: [], mode: .ask), .allow)
        XCTAssertEqual(access("com.apple.Notes", saved: saved, session: [], mode: .allowAll), .deny, "a saved refusal wins over --allow-all")
        XCTAssertEqual(access("com.apple.Maps", saved: saved, session: ["com.apple.Maps"], mode: .ask), .allow)
        XCTAssertEqual(access("com.apple.Maps", saved: saved, session: [], mode: .ask), .ask)
        XCTAssertEqual(access("com.apple.Maps", saved: saved, session: [], mode: .allowAll), .allow)
    }

    func testStoreRoundTripIsPrivate() throws {
        let store = ApprovalStore(url: folder.appendingPathComponent("approvals.json"))
        XCTAssertTrue(store.load().isEmpty)
        try store.save("com.apple.TextEdit", name: "TextEdit", allowed: true)
        try store.save("com.apple.Notes", name: "Notes", allowed: false)
        XCTAssertEqual(store.load()["com.apple.TextEdit"]?.allowed, true)
        XCTAssertEqual(store.load()["com.apple.Notes"]?.allowed, false)
        let mode = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        try store.save("com.apple.Notes", name: "Notes", allowed: nil)
        XCTAssertNil(store.load()["com.apple.Notes"])
        try store.reset()
        XCTAssertTrue(store.load().isEmpty)
    }

    func testStoreDropsInvalidEntries() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("approvals.json")
        try Data(#"{"com.apple.TextEdit":{"name":"TextEdit","decision":"allow"},"bad id!":{"decision":"allow"},"com.x.y":{"decision":"maybe"}}"#.utf8).write(to: url)
        XCTAssertEqual(Array(ApprovalStore(url: url).load().keys), ["com.apple.TextEdit"])
    }

    func testApprovalAnswers() throws {
        let store = ApprovalStore(url: folder.appendingPathComponent("approvals.json"))
        let approvals = Approvals(store: store)
        let maps = Target(url: nil, bundleId: "com.apple.Maps", name: "Maps")
        var asked = 0
        approvals.ask = { _, _ in asked += 1; return .session }
        try approvals.check(maps, agentName: "Test")
        try approvals.check(maps, agentName: "Test")
        XCTAssertEqual(asked, 1, "allowed for the session: asked once")
        XCTAssertNil(store.load()["com.apple.Maps"], "a session approval is not saved")

        let notes = Target(url: nil, bundleId: "com.apple.Notes", name: "Notes")
        approvals.ask = { _, _ in .always }
        try approvals.check(notes, agentName: "Test")
        XCTAssertEqual(store.load()["com.apple.Notes"]?.allowed, true)

        let mail = Target(url: nil, bundleId: "com.apple.mail", name: "Mail")
        approvals.ask = { _, _ in .deny }
        XCTAssertThrowsError(try approvals.check(mail, agentName: "Test"))
        XCTAssertNil(store.load()["com.apple.mail"], "a refusal applies to that request only")
    }
}

final class ToolCatalogTests: XCTestCase {
    func testToolsMatchEngineOperations() {
        XCTAssertEqual(ToolCatalog.tools.map { $0["name"] as? String ?? "" }, Engine.toolOperations)
        for tool in ToolCatalog.tools where tool["name"] as? String != "list_apps" {
            let schema = tool["inputSchema"] as! [String: Any]
            XCTAssertEqual((schema["required"] as? [String])?.first, "app", "\(tool["name"]!) needs the app")
            XCTAssertNotNil(try? JSONSerialization.data(withJSONObject: tool), "\(tool["name"]!) is valid JSON")
        }
    }
    func testValidation() {
        let click = ToolCatalog.schema(of: "click")!
        XCTAssertNil(ToolCatalog.validate(["app": "TextEdit", "element_index": 3], against: click))
        XCTAssertNil(ToolCatalog.validate(["app": "TextEdit", "x": 10.5, "y": 20, "extra": "ignored"], against: click))
        XCTAssertNotNil(ToolCatalog.validate(["element_index": 3], against: click), "app is required")
        XCTAssertNotNil(ToolCatalog.validate(["app": "TextEdit", "element_index": 1.5], against: click))
        XCTAssertNotNil(ToolCatalog.validate(["app": "TextEdit", "element_index": true], against: click))
        XCTAssertNotNil(ToolCatalog.validate(["app": "TextEdit", "mouse_button": "side"], against: click))
        XCTAssertNotNil(ToolCatalog.validate(["app": ""], against: click))
        let state = ToolCatalog.schema(of: "get_app_state")!
        XCTAssertNil(ToolCatalog.validate(["app": "Notes", "disableDiff": true], against: state))
        XCTAssertNotNil(ToolCatalog.validate(["app": "Notes", "disableDiff": 1], against: state))
        let press = ToolCatalog.schema(of: "press_key")!
        XCTAssertNil(ToolCatalog.validate(["app": "Notes", "steps": ["keydown shift", "key a", "keyup shift"], "auto_repeat": true], against: press))
        XCTAssertNotNil(ToolCatalog.validate(["app": "Notes", "steps": "key a"], against: press), "steps is a list")
        XCTAssertNotNil(ToolCatalog.validate(["app": "Notes", "steps": ["key a", 3]], against: press), "of strings")
        XCTAssertNotNil(ToolCatalog.validate(["app": "Notes", "steps": Array(repeating: "key a", count: 101)], against: press), "100 steps at most")
    }
}

final class FakeExecutor: ToolExecutor {
    var calls: [(String, [String: Any], String)] = []
    func call(_ name: String, _ arguments: [String: Any], agentName: String) -> ToolResult {
        calls.append((name, arguments, agentName))
        return .text("ok \(name)")
    }
}

final class MCPServerTests: XCTestCase {
    var output: [[String: Any]] = []
    let lock = NSLock()
    var executor = FakeExecutor()
    lazy var server = MCPServer(executor: executor) { [unowned self] data in
        lock.lock(); output.append(try! JSONSerialization.jsonObject(with: data) as! [String: Any]); lock.unlock()
    }
    func send(_ object: [String: Any]) { server.receive(String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)) }
    func last() -> [String: Any] { lock.lock(); defer { lock.unlock() }; return output.last ?? [:] }

    func testInitializeNegotiatesVersionAndNamesTheAgent() {
        send(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18", "clientInfo": ["name": "claude-code", "title": "Claude Code"]]])
        let result = last()["result"] as! [String: Any]
        XCTAssertEqual(result["protocolVersion"] as? String, "2025-06-18")
        XCTAssertEqual((result["serverInfo"] as? [String: Any])?["version"] as? String, Version.current)
        XCTAssertNotNil((result["capabilities"] as? [String: Any])?["tools"])
        XCTAssertEqual(server.agentName, "Claude Code")
        send(["jsonrpc": "2.0", "id": 2, "method": "initialize", "params": ["protocolVersion": "1999-01-01"]])
        XCTAssertEqual((last()["result"] as? [String: Any])?["protocolVersion"] as? String, MCPServer.supportedVersions[0])
    }
    func testListPingAndErrors() {
        send(["jsonrpc": "2.0", "id": 1, "method": "tools/list"])
        XCTAssertEqual(((last()["result"] as? [String: Any])?["tools"] as? [Any])?.count, 13)
        send(["jsonrpc": "2.0", "id": 2, "method": "ping"])
        XCTAssertEqual(last()["id"] as? Int, 2)
        XCTAssertNotNil(last()["result"])
        send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        XCTAssertEqual(output.count, 2, "notifications get no answer")
        send(["jsonrpc": "2.0", "id": 3, "method": "resources/list"])
        XCTAssertEqual((last()["error"] as? [String: Any])?["code"] as? Int, -32601)
        send(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "format_disk"]])
        XCTAssertEqual((last()["error"] as? [String: Any])?["code"] as? Int, -32602)
        server.receive("{not json")
        XCTAssertEqual((last()["error"] as? [String: Any])?["code"] as? Int, -32700)
    }
    func testToolCalls() {
        send(["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "click", "arguments": ["element_index": 2]]])
        let invalid = last()["result"] as! [String: Any]
        XCTAssertEqual(invalid["isError"] as? Bool, true, "invalid arguments are a tool error the model can fix")
        XCTAssertTrue(executor.calls.isEmpty)

        send(["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "get_app_state", "arguments": ["app": "TextEdit"]]])
        server.queue.sync {}
        let result = last()["result"] as! [String: Any]
        XCTAssertEqual(last()["id"] as? Int, 2)
        XCTAssertEqual(result["isError"] as? Bool, false)
        XCTAssertEqual(((result["content"] as? [[String: Any]])?.first)?["text"] as? String, "ok get_app_state")
        XCTAssertEqual(executor.calls.first?.0, "get_app_state")
    }
}

final class LineServerTests: XCTestCase {
    func testAnswersCarryTheRequestId() {
        let unknown = LineServer.answer(["id": 7, "op": "format_disk"])
        XCTAssertEqual(unknown["id"] as? Int, 7)
        XCTAssertNotNil(unknown["error"])
        let permissions = LineServer.answer(["id": "a", "op": "permissions"])
        XCTAssertNotNil((permissions["result"] as? [String: Any])?["accessibility"])
    }
}

final class MenuTests: XCTestCase {
    let file = ["New", "Open…", "Export", "Save As…", "Close"].map { MenuEntry(title: $0) }
    func testExactTitleBeatsLooseOne() {
        let entries = [MenuEntry(title: "open"), MenuEntry(title: "Open…")]
        XCTAssertEqual(matchMenuTitle("Open…", in: entries), .found(1))
        XCTAssertEqual(matchMenuTitle("open", in: entries), .found(0))
    }
    func testCaseAndEllipsisAreIgnored() {
        XCTAssertEqual(matchMenuTitle("save as...", in: file), .found(3))
        XCTAssertEqual(matchMenuTitle("SAVE AS", in: file), .found(3))
        XCTAssertEqual(matchMenuTitle("Open…", in: [MenuEntry(title: "Open...")]), .found(0))
        XCTAssertEqual(matchMenuTitle("Save  As", in: [MenuEntry(title: "Save\u{00A0}As…")]), .found(0))
    }
    func testNoMatchNamesTheClosestTitles() {
        guard case .missing(let closest) = matchMenuTitle("Exprt", in: file) else { return XCTFail("matched") }
        XCTAssertEqual(closest.first, "Export")
        XCTAssertLessThanOrEqual(closest.count, 5)
        guard case .missing(let near) = matchMenuTitle("Save", in: file) else { return XCTFail("matched") }
        XCTAssertEqual(near.first, "Save As…", "a title containing the request comes first")
    }
    func testShortcuts() {
        XCTAssertEqual(shortcutText("s", modifiers: 1), "⇧⌘S")
        XCTAssertEqual(shortcutText("z", modifiers: 0), "⌘Z")
        XCTAssertEqual(shortcutText("f", modifiers: 4 | 2), "⌃⌥⌘F")
        XCTAssertEqual(shortcutText("1", modifiers: 8), "1", "bit 3 means no Command")
        XCTAssertEqual(shortcutText("", modifiers: 0), "")
        XCTAssertEqual(shortcutText("\t", modifiers: 4), "⌃⌘⇥", "Dorico's Next Tab reports a Tab character")
        XCTAssertEqual(shortcutText("\u{1}", modifiers: 0), "", "an unnamed control character is left out")
    }
    func testListingFormat() {
        let items = [MenuEntry(title: "Save As…", shortcut: "⇧⌘S"), MenuEntry(title: "Show Rulers", mark: "✓"),
                     MenuEntry(title: "Paste", enabled: false, shortcut: "⌘V"), MenuEntry(title: "Export", hasSubmenu: true)]
        XCTAssertEqual(formatMenu(app: "Dorico", path: ["File"], entries: items), """
            Dorico > File:
            - Save As…  ⇧⌘S
            - Show Rulers [checked]
            - Paste  ⌘V [disabled]
            - Export [submenu]
            Add a [submenu] title to the path to list it.
            """)
        XCTAssertTrue(formatMenu(app: "Dorico", path: [], entries: [MenuEntry(title: "File")]).hasPrefix("Menu bar of Dorico:\n- File"))
    }
    func testMenuToolSchemas() {
        let click = ToolCatalog.schema(of: "click_menu_item")!
        XCTAssertNil(ToolCatalog.validate(["app": "Dorico", "path": ["File", "Export", "MusicXML…"]], against: click))
        XCTAssertNotNil(ToolCatalog.validate(["app": "Dorico"], against: click), "path is required")
        XCTAssertNotNil(ToolCatalog.validate(["app": "Dorico", "path": []], against: click))
        XCTAssertNotNil(ToolCatalog.validate(["app": "Dorico", "path": ["File", 3]], against: click), "items are checked one by one")
        XCTAssertNotNil(ToolCatalog.validate(["app": "Dorico", "path": ["File", ""]], against: click))
        XCTAssertNotNil(ToolCatalog.validate(["app": "Dorico", "path": "File"], against: click))
        let list = ToolCatalog.schema(of: "list_menu")!
        XCTAssertNil(ToolCatalog.validate(["app": "Dorico"], against: list))
        XCTAssertNil(ToolCatalog.validate(["app": "Dorico", "path": NSNull()], against: list), "null counts as absent")
    }
    func testBlankTitleMatchesNothing() {
        let entries = [MenuEntry(title: "…"), MenuEntry(title: "Open…")]
        guard case .missing = matchMenuTitle("   ", in: entries) else { return XCTFail("a blank title found an item") }
        guard case .missing = matchMenuTitle("...", in: entries) else { return XCTFail("an ellipsis alone found an item") }
    }
    func testArrowKeysAreNotPrintedRaw() {
        XCTAssertEqual(shortcutText("\u{F700}", modifiers: 0), "")
    }
}

final class WindowTests: XCTestCase {
    // Dorico's Save prompt: a dialog the score window cannot be closed past.
    let score = WindowInfo(role: "AXWindow", title: "Song in Song – 2", focused: true)
    let dialog = WindowInfo(role: "AXDialog", title: "", modal: true)
    func testModalDialogIsPreferredOverTheFocusedWindow() throws {
        let pick = try XCTUnwrap(try chooseWindow([score, dialog], requested: nil))
        XCTAssertEqual(pick.index, 1)
        XCTAssertNotNil(pick.reason)
    }
    func testSheetOfTheFocusedWindowBeatsOtherModals() throws {
        let other = WindowInfo(role: "AXWindow", title: "B")
        let sheet = WindowInfo(role: "AXSheet", modal: true, parent: 1)
        let pick = try chooseWindow([other, WindowInfo(role: "AXWindow", title: "A", focused: true), sheet, dialog], requested: nil)
        XCTAssertEqual(pick?.index, 2)
    }
    func testFocusedWindowWithoutAModal() throws {
        let back = WindowInfo(role: "AXWindow", title: "Back")
        XCTAssertEqual(try chooseWindow([back, score], requested: nil)?.index, 1)
        XCTAssertNil(try chooseWindow([back, score], requested: nil)?.reason)
        XCTAssertEqual(try chooseWindow([back, WindowInfo(role: "AXWindow", main: true)], requested: nil)?.index, 1, "main when none is focused")
        XCTAssertEqual(try chooseWindow([back, WindowInfo(role: "AXWindow")], requested: nil)?.index, 0)
        XCTAssertNil(try chooseWindow([], requested: nil))
    }
    func testMinimizedModalIsIgnored() throws {
        var hidden = dialog; hidden.minimized = true
        XCTAssertEqual(try chooseWindow([score, hidden], requested: nil)?.index, 0)
    }
    func testRequestedWindowWins() throws {
        XCTAssertEqual(try chooseWindow([score, dialog], requested: 0)?.index, 0)
        XCTAssertThrowsError(try chooseWindow([score, dialog], requested: 2))
    }
    func testBlockedWindows() {
        XCTAssertEqual(blockingWindow([score, dialog], 0), 1)
        XCTAssertNil(blockingWindow([score, dialog], 1), "the dialog itself is not blocked")
        XCTAssertNil(blockingWindow([score], 0))
        let sheet = WindowInfo(role: "AXSheet", modal: true, parent: 0)
        XCTAssertNil(blockingWindow([score, WindowInfo(role: "AXWindow", title: "B"), sheet], 1), "a sheet blocks only its own window")
        XCTAssertEqual(blockingWindow([score, WindowInfo(role: "AXWindow", title: "B"), sheet], 0), 2)
    }
    func testListing() {
        XCTAssertNil(windowListing([score], chosen: 0), "nothing to list for one window")
        var hidden = WindowInfo(role: "AXWindow", title: "Parts")
        hidden.minimized = true; hidden.offscreen = true
        XCTAssertEqual(windowListing([score, dialog, hidden], chosen: 1), """
            Windows (pass window: N to get_app_state to read another):
            0 window "Song in Song – 2" (focused, blocked by modal 1)
            1 dialog "" (shown, modal)
            2 window "Parts" (blocked by modal 1, minimized, off-screen)
            """)
    }
    func testDialogBySubroleIsNamedADialog() {
        // Dorico's Save prompt is an AXWindow whose subrole says dialog.
        let prompt = WindowInfo(role: "AXWindow", subrole: "AXDialog", title: "", modal: true)
        XCTAssertTrue(windowListing([score, prompt], chosen: 1)!.contains("1 dialog \"\" (shown, modal)"))
    }
    func testSheetOfAnotherWindowDoesNotTakeOverTheFocusedOne() {
        let a = WindowInfo(role: "AXWindow", title: "A", focused: true), b = WindowInfo(role: "AXWindow", title: "B")
        let sheet = WindowInfo(role: "AXSheet", title: "", modal: true, parent: 1)
        XCTAssertEqual(try chooseWindow([a, b, sheet], requested: nil)?.index, 0)
    }
    func testNoWindowAndARequestSaysSo() {
        XCTAssertThrowsError(try chooseWindow([], requested: 0)) { XCTAssertTrue("\($0)".contains("no open window") || ($0 as? Failure)?.message.contains("no open window") == true) }
    }
    func testNoScreensIsNotOffscreen() {
        XCTAssertFalse(isOffscreen(CGRect(x: 0, y: 0, width: 10, height: 10), screens: []))
    }
    func testOffscreen() {
        let screens = [CGRect(x: 0, y: 0, width: 1000, height: 800), CGRect(x: 1000, y: 0, width: 500, height: 800)]
        XCTAssertFalse(isOffscreen(CGRect(x: 900, y: 100, width: 300, height: 300), screens: screens), "across two screens")
        XCTAssertTrue(isOffscreen(CGRect(x: -5000, y: 100, width: 300, height: 300), screens: screens))
        XCTAssertFalse(isOffscreen(.zero, screens: screens), "no size is no verdict")
    }
    func testGetAppStateSchemaTakesAWindow() {
        let state = ToolCatalog.schema(of: "get_app_state")!
        XCTAssertNil(ToolCatalog.validate(["app": "Dorico", "window": 2], against: state))
        XCTAssertNil(ToolCatalog.validate(["app": "Dorico", "window": NSNull()], against: state))
        XCTAssertNotNil(ToolCatalog.validate(["app": "Dorico", "window": -1], against: state))
        XCTAssertNotNil(ToolCatalog.validate(["app": "Dorico", "window": "2"], against: state))
    }
}

final class DisplayTests: XCTestCase {
    private let main = CGRect(x: 0, y: 0, width: 1512, height: 982)

    func testOneScreen() {
        XCTAssertEqual(Displays.primaryHeight([main]), 982)
        XCTAssertEqual(Displays.appKitPoint(CGPoint(x: 10, y: 20), primaryHeight: 982), CGPoint(x: 10, y: 962))
        XCTAssertEqual(Displays.appKitFrame(CGRect(x: 100, y: 50, width: 300, height: 200), primaryHeight: 982), CGRect(x: 100, y: 732, width: 300, height: 200))
    }
    func testSecondScreenToTheLeftHasNegativeX() {
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(Displays.appKitFrame(left, primaryHeight: 982), CGRect(x: -1920, y: -98, width: 1920, height: 1080))
        XCTAssertEqual(Displays.appKitPoint(CGPoint(x: -100, y: 30), primaryHeight: 982), CGPoint(x: -100, y: 952))
        XCTAssertFalse(isOffscreen(CGRect(x: -500, y: 100, width: 200, height: 200), screens: [main, left]))
        XCTAssertTrue(isOffscreen(CGRect(x: -2500, y: 100, width: 200, height: 200), screens: [main, left]))
    }
    func testSecondScreenAboveHasNegativeY() {
        let above = CGRect(x: 0, y: -1080, width: 1920, height: 1080)
        // Above the primary screen means a positive AppKit y.
        XCTAssertEqual(Displays.appKitFrame(above, primaryHeight: 982), CGRect(x: 0, y: 982, width: 1920, height: 1080))
        XCTAssertEqual(Displays.appKitPoint(CGPoint(x: 5, y: -10), primaryHeight: 982), CGPoint(x: 5, y: 992))
        XCTAssertFalse(isOffscreen(CGRect(x: 100, y: -500, width: 200, height: 200), screens: [main, above]))
    }
    func testRealDisplaysIncludeThePrimary() {
        let d = Displays.bounds()
        XCTAssertFalse(d.isEmpty)
        XCTAssertEqual(d.first?.origin, .zero)
    }
}
