import AppKit
import ApplicationServices

// list_menu and click_menu_item: an app's menu bar through accessibility, in the background.
// The menu bar is not in get_app_state's tree (it belongs to the app, not the window), and ⌃F2 or the Help search
// need the app in front. Items are read and pressed in place, so no menu opens on screen where AppKit allows.

/// One item of a menu as the agent reads it. Separators are left out when reading.
struct MenuEntry: Equatable {
    var title: String
    var enabled = true
    /// The mark in front of the item: "✓" for on, "–" for mixed; nil for none.
    var mark: String?
    var shortcut = ""
    var hasSubmenu = false
}

// Matching ignores case, spacing and ellipsis (… or ...): "export musicxml" finds "Export MusicXML…".
func normalizedTitle(_ s: String) -> String {
    s.replacingOccurrences(of: "...", with: "…").replacingOccurrences(of: "…", with: "")
        .replacingOccurrences(of: "\u{00A0}", with: " ")
        .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
}

enum MenuMatch: Equatable { case found(Int), missing(closest: [String]) }

/// The item titled `wanted`: an exact title first, then a normalized one. With no match, the closest titles of the level.
func matchMenuTitle(_ wanted: String, in entries: [MenuEntry]) -> MenuMatch {
    if let i = entries.firstIndex(where: { $0.title == wanted }) { return .found(i) }
    let key = normalizedTitle(wanted)
    if key.isEmpty { return .missing(closest: entries.prefix(5).map { $0.title }) }
    if let i = entries.firstIndex(where: { normalizedTitle($0.title) == key }) { return .found(i) }
    let ranked = entries.map { entry -> (String, Int) in
        let t = normalizedTitle(entry.title)
        // Titles that contain the request (or the other way round) come before the rest, then the nearest by spelling.
        let near = !key.isEmpty && (t.contains(key) || (!t.isEmpty && key.contains(t)))
        return (entry.title, near ? -1 : editDistance(key, t))
    }
    return .missing(closest: ranked.sorted { $0.1 < $1.1 }.prefix(5).map { $0.0 })
}
func editDistance(_ a: String, _ b: String) -> Int {
    let a = Array(a), b = Array(b)
    if a.isEmpty { return b.count }
    if b.isEmpty { return a.count }
    var row = Array(0...b.count)
    for i in 1...a.count {
        var diagonal = row[0]
        row[0] = i
        for j in 1...b.count {
            let up = row[j]
            row[j] = min(row[j] + 1, row[j - 1] + 1, diagonal + (a[i - 1] == b[j - 1] ? 0 : 1))
            diagonal = up
        }
    }
    return row[b.count]
}

/// ⇧⌘S from the item's AXMenuItemCmdChar and AXMenuItemCmdModifiers (bit 0 Shift, 1 Option, 2 Control, 3 no Command).
func shortcutText(_ char: String, modifiers: Int) -> String {
    // Keys without a printable character come as control characters (Dorico's ⌃Tab) or private-use ones (arrows): name them or leave them out.
    let named = ["\t": "⇥", "\r": "↩", "\u{3}": "⌤", " ": "Space", "\u{1B}": "⎋", "\u{7F}": "⌫", "\u{8}": "⌫"]
    let key = named[char] ?? (char.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.generalCategory == .privateUse } ? "" : char.uppercased())
    guard !key.isEmpty else { return "" }
    var out = ""
    if modifiers & 4 != 0 { out += "⌃" }
    if modifiers & 2 != 0 { out += "⌥" }
    if modifiers & 1 != 0 { out += "⇧" }
    if modifiers & 8 == 0 { out += "⌘" }
    return out + key
}

/// "Save As…  ⇧⌘S [checked] [disabled] [submenu]"
func formatMenuEntry(_ e: MenuEntry) -> String {
    var s = e.title
    if !e.shortcut.isEmpty { s += "  \(e.shortcut)" }
    if let mark = e.mark { s += " [\(mark == "✓" ? "checked" : mark == "–" || mark == "-" ? "mixed" : "marked \(mark)")]" }
    if !e.enabled { s += " [disabled]" }
    if e.hasSubmenu { s += " [submenu]" }
    return s
}
func formatMenu(app: String, path: [String], entries: [MenuEntry]) -> String {
    let heading = path.isEmpty ? "Menu bar of \(app):" : "\(app) > \(path.joined(separator: " > ")):"
    if entries.isEmpty { return heading + "\n(no items)" }
    var text = heading + "\n" + entries.map { "- " + formatMenuEntry($0) }.joined(separator: "\n")
    if path.isEmpty { text += "\nGive path [\"<menu>\"] to list one, and a full path to click_menu_item." }
    else if entries.contains(where: { $0.hasSubmenu }) { text += "\nAdd a [submenu] title to the path to list it." }
    return text
}

// ----- Reading and pressing, on the real menu bar -----
struct MenuLevel { let entries: [MenuEntry]; let elements: [AXUIElement] }

// The items of a menu bar or of a menu. Items without a title are separators.
func readMenuLevel(_ container: AXUIElement) -> MenuLevel {
    var entries: [MenuEntry] = [], elements: [AXUIElement] = []
    for item in children(container) {
        let role = str(item, kAXRoleAttribute) ?? ""
        guard role == "AXMenuItem" || role == "AXMenuBarItem" else { continue }
        let title = (str(item, kAXTitleAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { continue }
        let mods = (attr(item, "AXMenuItemCmdModifiers") as? NSNumber)?.intValue ?? 0
        let mark = (str(item, "AXMenuItemMarkChar") ?? "").trimmingCharacters(in: .whitespaces)
        entries.append(MenuEntry(title: title, enabled: bool(item, kAXEnabledAttribute) ?? true, mark: mark.isEmpty ? nil : mark,
                                 shortcut: shortcutText(str(item, "AXMenuItemCmdChar") ?? "", modifiers: mods),
                                 hasSubmenu: children(item).contains { str($0, kAXRoleAttribute) == "AXMenu" }))
        elements.append(item)
    }
    return MenuLevel(entries: entries, elements: elements)
}

// Walks the path from the menu bar. Returns the level reached and the element of the last title (nil for an empty path).
func walkMenu(_ appEl: AXUIElement, _ app: String, _ path: [String]) throws -> (level: MenuLevel, item: AXUIElement?, entry: MenuEntry?, titles: [String]) {
    guard let bar = attr(appEl, kAXMenuBarAttribute).flatMap({ CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }) else { throw Failure("\(app) has no menu bar it exposes. Use get_app_state and its window instead.") }
    // The Apple menu belongs to the system, not the app: Sleep, Restart, Recent Items. Approvals cover the app only.
    var level = readMenuLevel(bar)
    if let apple = level.entries.firstIndex(where: { $0.title == "Apple" }) {
        level = MenuLevel(entries: level.entries.enumerated().filter { $0.offset != apple }.map { $0.element }, elements: level.elements.enumerated().filter { $0.offset != apple }.map { $0.element })
    }
    var item: AXUIElement?, entry: MenuEntry?, titles: [String] = []
    for (depth, wanted) in path.enumerated() {
        switch matchMenuTitle(wanted, in: level.entries) {
        case .missing(let closest):
            let where_ = titles.isEmpty ? "in the menu bar" : "in \(titles.joined(separator: " > "))"
            if closest.isEmpty { throw Failure("No menu item \"\(wanted)\" \(where_): that menu has no items now.") }
            throw Failure("No menu item \"\(wanted)\" \(where_). Closest: \(closest.map { "\"\($0)\"" }.joined(separator: ", ")).")
        case .found(let i):
            item = level.elements[i]; entry = level.entries[i]; titles.append(level.entries[i].title)
            guard depth < path.count - 1 else { return (level, item, entry, titles) }
            guard let submenu = children(level.elements[i]).first(where: { str($0, kAXRoleAttribute) == "AXMenu" }) else {
                throw Failure("\"\(level.entries[i].title)\" has no submenu, so \"\(path[depth + 1])\" cannot be inside it.")
            }
            if !level.entries[i].enabled { throw Failure("\"\(level.entries[i].title)\" is disabled.") }
            level = readMenuLevel(submenu)
        }
    }
    return (level, item, entry, titles)
}

func menuTarget(_ input: [String: Any]) throws -> (app: NSRunningApplication, appEl: AXUIElement) {
    guard AXIsProcessTrusted() else { throw Failure(ACCESSIBILITY_DENIED) }
    guard !screenLocked() else { throw Failure(SCREEN_LOCKED) }
    let target = try resolve(input["app"] as? String ?? "")
    guard let app = target.running, !app.isTerminated else { throw Failure("\(target.name) is not running: call get_app_state to open it first.") }
    // The indicator follows the app being driven, not the last one read with get_app_state.
    if let session = session(for: app.processIdentifier) { Indicator.follow(app, nil, session) }
    return (app, appElement(app))
}
func menuPath(_ input: [String: Any]) throws -> [String] {
    guard let raw = input["path"], !(raw is NSNull) else { return [] }
    guard let list = raw as? [Any], case let strings = list.compactMap({ $0 as? String }), strings.count == list.count else { throw Failure("path must be a list of menu titles, such as [\"File\", \"Export\", \"MusicXML…\"].") }
    return strings
}

func listMenu(_ input: [String: Any]) throws -> String {
    let (app, appEl) = try menuTarget(input)
    let path = try menuPath(input), name = app.localizedName ?? app.bundleIdentifier ?? "the app"
    let reached = try walkMenu(appEl, name, path)
    if path.isEmpty { return formatMenu(app: name, path: [], entries: reached.level.entries) }
    guard let item = reached.item, let submenu = children(item).first(where: { str($0, kAXRoleAttribute) == "AXMenu" }) else {
        throw Failure("\"\(reached.titles.last ?? "")\" is an item, not a menu: click it with click_menu_item.")
    }
    return formatMenu(app: name, path: reached.titles, entries: readMenuLevel(submenu).entries)
}

func clickMenuItem(_ input: [String: Any]) throws -> String {
    let (app, appEl) = try menuTarget(input)
    let path = try menuPath(input), name = app.localizedName ?? app.bundleIdentifier ?? "the app"
    guard !path.isEmpty else { throw Failure("Give the path of the item, such as [\"File\", \"Export\", \"MusicXML…\"].") }
    let reached = try walkMenu(appEl, name, path)
    guard let item = reached.item, let entry = reached.entry else { throw Failure("No such menu item.") }
    let shown = reached.titles.joined(separator: " > ")
    if path.count == 1 || entry.hasSubmenu { throw Failure("\"\(shown)\" is a menu, not an item: list_menu with this path shows what is inside it.") }
    if !entry.enabled { throw Failure("\"\(shown)\" is disabled: the app does not allow it now (a dialog may be open, or nothing is selected).") }
    Indicator.cursor(nil)
    let pressed = AXUIElementPerformAction(item, kAXPressAction as CFString)
    // An item that opens a dialog and waits for it (Open…, Save…) can time out the press although it ran.
    if pressed == .cannotComplete { return "Chose \"\(shown)\", but \(name) did not answer in time: it may have opened a dialog. Call get_app_state to see." }
    guard pressed == .success else { throw Failure("\(name) refused \"\(shown)\": it may need the app in front, or its menu to be open.") }
    return "Chose \"\(shown)\"."
}
