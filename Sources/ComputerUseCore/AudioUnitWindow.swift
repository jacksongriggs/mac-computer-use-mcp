import AppKit
import ApplicationServices

// MainStage owns the panel and toolbar. Its embedded AU view lives in a separate
// Apple service, with a backing window not in the on-screen window list.
struct AudioUnitWindow {
    let pid: pid_t
    let id: CGWindowID
    let bounds: CGRect

    static func match(in windows: [Self], pid: pid_t, view: CGRect, panel: CGRect, point: CGPoint) -> Self? {
        guard panel.contains(view), view.contains(point) else { return nil }
        let matches = windows.filter { $0.pid == pid && $0.bounds == view }
        return matches.count == 1 ? matches.first : nil
    }

    static func current() -> [Self] {
        let list = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict) else { return nil }
            return Self(pid: pid, id: id, bounds: bounds)
        }
    }
}

extension Context {
    // Resolve once at mouse-down so an entire drag stays in the same view.
    func pointerContext(at point: CGPoint) -> Context {
        guard app.bundleIdentifier == "com.apple.mainstage3",
              let window = session.shownWindow, let panel = session.windowFrame,
              frame(window) == panel, panel.contains(point) else { return self }
        for view in children(window) {
            var pid: pid_t = 0
            guard AXUIElementGetPid(view, &pid) == .success, pid != app.processIdentifier,
                  let bounds = frame(view), bounds.contains(point),
                  let service = NSRunningApplication(processIdentifier: pid),
                  let path = service.executableURL?.path,
                  ["AUHostingServiceXPC", "AUHostingServiceXPC_arrow"].contains(where: {
                      path == "/System/Library/Frameworks/AudioToolbox.framework/XPCServices/\($0).xpc/Contents/MacOS/\($0)"
                  }),
                  let target = AudioUnitWindow.match(in: AudioUnitWindow.current(), pid: pid, view: bounds,
                                                     panel: panel, point: point) else { continue }
            let child = AppSession()
            child.windowID = target.id
            child.windowFrame = target.bounds
            return Context(app: service, session: child, appEl: appElement(service))
        }
        return self
    }
}
