import AppKit
import ApplicationServices

// The windows of an app, as get_app_state reports them: which one it reads, and the others it lists.
// A modal dialog or sheet comes first, because it blocks the window behind it (whose controls are then disabled).

struct WindowInfo: Equatable {
    var role: String            // AXWindow, AXSheet or AXDialog
    var subrole: String?        // an AXWindow can be a dialog by subrole (Dorico's Save prompt)
    var title = ""
    var modal = false
    var minimized = false
    var offscreen = false
    var focused = false
    var main = false
    /// For a sheet, the index of the window it hangs from.
    var parent: Int?
}

func windowKind(_ w: WindowInfo) -> String { roleName(w.role, w.subrole) }

/// The window to read: the one asked for by its number, else a modal dialog or sheet, else the focused, main or first window.
/// `reason` says why when it is not the focused one.
func chooseWindow(_ windows: [WindowInfo], requested: Int?) throws -> (index: Int, reason: String?)? {
    if let requested {
        guard !windows.isEmpty else { throw Failure("This app has no open window to read.") }
        guard windows.indices.contains(requested) else { throw Failure("This app has no window \(requested): the windows are numbered 0 to \(windows.count - 1) in the latest state.") }
        return (requested, nil)
    }
    guard !windows.isEmpty else { return nil }
    let focused = windows.firstIndex { $0.focused } ?? windows.firstIndex { $0.main } ?? 0
    // A sheet of the focused window first, then any other open modal one.
    let modal = windows.indices.filter { windows[$0].modal && !windows[$0].minimized }
    if let pick = modal.first(where: { windows[$0].parent == focused }) ?? modal.first(where: { $0 == focused }) ?? modal.first(where: { windows[$0].parent == nil }), pick != focused {
        return (pick, "Showing the modal \(windowKind(windows[pick])) \(pick), which blocks the window in focus (\(focused)).")
    }
    return (focused, nil)
}

/// The modal window that blocks `index`: its own sheet, or a modal dialog of the app that is not a sheet of another window.
func blockingWindow(_ windows: [WindowInfo], _ index: Int) -> Int? {
    guard windows.indices.contains(index), !windows[index].modal else { return nil }
    let open = windows.indices.filter { windows[$0].modal && !windows[$0].minimized }
    return open.first { windows[$0].parent == index } ?? open.first { windows[$0].parent == nil }
}

/// One line per window, numbered as get_app_state's `window` argument.
func windowListing(_ windows: [WindowInfo], chosen: Int) -> String? {
    guard windows.count > 1 else { return nil }
    let lines = windows.indices.map { i -> String in
        let w = windows[i]
        var notes: [String] = []
        if i == chosen { notes.append("shown") }
        if w.focused { notes.append("focused") }
        if w.modal { notes.append("modal") }
        if let by = blockingWindow(windows, i) { notes.append("blocked by modal \(by)") }
        if w.minimized { notes.append("minimized") }
        if w.offscreen { notes.append("off-screen") }
        if let parent = w.parent { notes.append("sheet of \(parent)") }
        return "\(i) \(windowKind(w)) \"\(w.title)\"" + (notes.isEmpty ? "" : " (\(notes.joined(separator: ", ")))")
    }
    return "Windows (pass window: N to get_app_state to read another):\n" + lines.joined(separator: "\n")
}

/// Whether a window lies outside every screen (frames in the same coordinates).
func isOffscreen(_ frame: CGRect, screens: [CGRect]) -> Bool {
    guard frame.width > 0, frame.height > 0, !screens.isEmpty else { return false }
    return !screens.contains { $0.intersects(frame) }
}

// ----- Reading the real windows -----
struct AppWindows { var infos: [WindowInfo] = []; var elements: [AXUIElement] = [] }

/// Screens in accessibility coordinates (origin top left of the main screen).
func screenFrames() -> [CGRect] {
    guard let main = NSScreen.screens.first else { return [] }
    return NSScreen.screens.map { CGRect(x: $0.frame.minX, y: main.frame.maxY - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height) }
}

// Windows in the order the app reports them, each followed by the sheets hanging from it.
func collectWindows(_ appEl: AXUIElement) -> AppWindows {
    let kinds: Set<String> = ["AXWindow", "AXSheet", "AXDialog"]
    func element(_ name: String) -> AXUIElement? {
        guard let w = attr(appEl, name), CFGetTypeID(w) == AXUIElementGetTypeID(), kinds.contains(str(w as! AXUIElement, kAXRoleAttribute) ?? "") else { return nil }
        return (w as! AXUIElement)
    }
    var found = ((attr(appEl, kAXWindowsAttribute) as? [AXUIElement]) ?? []).filter { kinds.contains(str($0, kAXRoleAttribute) ?? "") }
    let focusedEl = element(kAXFocusedWindowAttribute), mainEl = element(kAXMainWindowAttribute)
    for extra in [focusedEl, mainEl] { if let extra, !found.contains(where: { CFEqual($0, extra) }) { found.append(extra) } }
    let screens = screenFrames()
    var out = AppWindows()
    func add(_ el: AXUIElement, parent: Int?) {
        let role = str(el, kAXRoleAttribute) ?? "AXWindow"
        let f = frame(el)
        out.infos.append(WindowInfo(role: role, subrole: str(el, kAXSubroleAttribute), title: (str(el, kAXTitleAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                    modal: role == "AXSheet" || bool(el, "AXModal") == true,
                                    minimized: bool(el, kAXMinimizedAttribute) == true,
                                    offscreen: f.map { isOffscreen($0, screens: screens) } ?? false,
                                    focused: focusedEl.map { CFEqual($0, el) } ?? false, main: mainEl.map { CFEqual($0, el) } ?? false, parent: parent))
        out.elements.append(el)
    }
    let has = { (el: AXUIElement) in out.elements.contains { CFEqual($0, el) } }
    // Windows first, so a sheet the app lists on its own still hangs from its window.
    for w in found where str(w, kAXRoleAttribute) != "AXSheet" && !has(w) {
        add(w, parent: nil)
        let at = out.infos.count - 1
        for sheet in children(w) where str(sheet, kAXRoleAttribute) == "AXSheet" && !has(sheet) { add(sheet, parent: at) }
    }
    for w in found where !has(w) { add(w, parent: nil) }
    return out
}
