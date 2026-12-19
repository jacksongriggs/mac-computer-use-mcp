import AppKit

// Key scripts (press_key with steps): xdotool words run in one call, such as keydown shift, key a, sleep 0.3, keyup
// shift. Holds and chords without leaving a key stuck: anything still down when the script ends, or when a step fails,
// is released before the call returns. The parsing and the runner are pure (events go to a closure) so tests can check them.

let KEY_SCRIPT_MAX_STEPS = 100
let KEY_SCRIPT_MAX_SECONDS = 10.0
let KEY_TAP_SECONDS = 0.02
// Modifier keys (left-hand codes) by the names MODIFIERS accepts; they go out as flagsChanged events.
let MODIFIER_KEYS: [String: (CGKeyCode, CGEventFlags)] = ["shift": (56, .maskShift), "ctrl": (59, .maskControl), "control": (59, .maskControl),
    "alt": (58, .maskAlternate), "option": (58, .maskAlternate), "opt": (58, .maskAlternate), "super": (55, .maskCommand), "cmd": (55, .maskCommand),
    "command": (55, .maskCommand), "meta": (55, .maskCommand), "win": (55, .maskCommand), "fn": (63, .maskSecondaryFn)]

struct ScriptKey: Equatable {
    let name: String
    let code: CGKeyCode
    let flags: CGEventFlags     // flags of the key itself: a combination ("key super+a") or the layout's Shift for "A"
    let modifier: CGEventFlags  // the flag a modifier key holds; empty for other keys
}
enum KeyStep: Equatable { case down(ScriptKey), up(ScriptKey), tap(ScriptKey), sleep(Double) }
struct KeyEventSpec: Equatable {
    let code: CGKeyCode
    let down: Bool
    let flags: CGEventFlags
    let modifier: Bool
    var isRepeat = false
}
struct KeyRepeat {
    let delay: Double, interval: Double
    static var system: KeyRepeat { KeyRepeat(delay: NSEvent.keyRepeatDelay, interval: max(0.015, NSEvent.keyRepeatInterval)) }
}

func parseKeyScript(_ lines: [String]) throws -> [KeyStep] {
    guard !lines.isEmpty else { throw Failure("steps is empty: give at least one step such as \"key Return\".") }
    guard lines.count <= KEY_SCRIPT_MAX_STEPS else { throw Failure("A key script has \(KEY_SCRIPT_MAX_STEPS) steps at most; split it into several calls.") }
    var steps: [KeyStep] = [], down: Set<CGKeyCode> = [], seconds = 0.0
    for (i, line) in lines.enumerated() {
        let words = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let word = words.first?.lowercased() ?? "", arg = words.count > 1 ? words[1] : ""
        func fail(_ why: String) -> Failure { Failure("Step \(i + 1) (\"\(line)\"): \(why)") }
        func key(single: Bool) throws -> ScriptKey {
            guard !arg.isEmpty else { throw fail("name a key.") }
            if let (code, flag) = MODIFIER_KEYS[arg.lowercased()] { return ScriptKey(name: arg, code: code, flags: [], modifier: flag) }
            if single && arg.count > 1 && arg.contains("+") { throw fail("\(word) takes one key; hold a modifier with its own keydown step.") }
            do { let (code, flags) = try parseKey(arg); return ScriptKey(name: arg, code: code, flags: flags, modifier: []) }
            catch let f as Failure { throw fail(f.message) }
        }
        switch word {
        case "keydown":
            let k = try key(single: true)
            guard down.insert(k.code).inserted else { throw fail("\(arg) is already down.") }
            steps.append(.down(k))
        case "keyup":
            let k = try key(single: true)
            guard down.remove(k.code) != nil else { throw fail("\(arg) is not down; keyup only releases a key from an earlier keydown.") }
            steps.append(.up(k))
        case "key":
            let k = try key(single: false)
            guard !down.contains(k.code) else { throw fail("\(arg) is already down.") }
            seconds += KEY_TAP_SECONDS
            steps.append(.tap(k))
        case "sleep":
            guard let s = Double(arg), s.isFinite, s >= 0 else { throw fail("sleep takes seconds, such as sleep 0.3.") }
            seconds += s
            steps.append(.sleep(s))
        default:
            throw fail("use keydown KEY, keyup KEY, key KEY or sleep SECONDS.")
        }
    }
    guard seconds <= KEY_SCRIPT_MAX_SECONDS + 1e-9 else { throw Failure("This key script takes \(String(format: "%.2f", seconds)) s; \(Int(KEY_SCRIPT_MAX_SECONDS)) s is the most for one call.") }
    return steps
}

/// Runs a parsed script. `check` runs before each step (and each repeat) and stops the script by throwing; `emit` posts
/// one event. Keys still down at the end, or after a failure, are released in reverse order. Returns the names of keys
/// released at the end; a failure is rethrown as a Failure naming the step and the keys released.
@discardableResult
func runKeyScript(_ steps: [KeyStep], repeats: KeyRepeat? = nil, check: (Int) throws -> Void = { _ in },
                  emit: (KeyEventSpec) throws -> Void, sleep: (Double) -> Void) throws -> [String] {
    var held: [ScriptKey] = []           // in the order they went down
    var repeating: (key: ScriptKey, since: Double, count: Int)?
    var now = 0.0, step = 0
    func mask() -> CGEventFlags { held.reduce([]) { $0.union($1.modifier) } }
    func event(_ k: ScriptKey, down: Bool, isRepeat: Bool = false) -> KeyEventSpec {
        KeyEventSpec(code: k.code, down: down, flags: mask().union(k.flags), modifier: !k.modifier.isEmpty, isRepeat: isRepeat)
    }
    func press(_ k: ScriptKey) throws {
        held.append(k) // counted as down before the post, so a failed post is still released
        try emit(event(k, down: true))
        repeating = k.modifier.isEmpty ? (k, now, 0) : nil
    }
    func release(_ k: ScriptKey) throws {
        held.removeAll { $0.code == k.code }
        if repeating?.key.code == k.code { repeating = nil }
        try emit(event(k, down: false))
    }
    func wait(_ seconds: Double) throws {
        let end = now + seconds
        while let repeats, let r = repeating {
            let at = r.since + repeats.delay + Double(r.count) * repeats.interval
            guard at <= end + 1e-9 else { break }
            if at > now { sleep(at - now); now = at }
            try check(step)
            try emit(event(r.key, down: true, isRepeat: true))
            repeating?.count += 1
        }
        if end > now { sleep(end - now); now = end }
    }
    func releaseAll() -> [String] {
        var names: [String] = []
        while let k = held.last {
            held.removeLast()
            try? emit(event(k, down: false)) // one failed release doesn't keep the others down
            names.append(k.name)
        }
        return names
    }
    do {
        for s in steps {
            step += 1
            try check(step)
            switch s {
            case .down(let k): try press(k)
            case .up(let k): try release(k)
            case .tap(let k):
                try press(k)
                try wait(KEY_TAP_SECONDS)
                try release(k)
            case .sleep(let seconds): try wait(seconds)
            }
        }
    } catch {
        let names = releaseAll()
        let why = (error as? Failure)?.message ?? error.localizedDescription
        throw Failure("Stopped at step \(step) of \(steps.count): \(why)" + (names.isEmpty ? "" : " Released \(names.joined(separator: ", "))."))
    }
    return releaseAll()
}
// ----- Real events -----
// Thread-safe CF object, created once at load, never reassigned.
nonisolated(unsafe) let hidSource = CGEventSource(stateID: .hidSystemState)
// Left-hand device bits (IOLLEvent.h) beside the generic masks, as a keyboard sends: some apps (JUCE, games) read them.
private let DEVICE_BITS: [(CGEventFlags, UInt64)] = [(.maskShift, 0x02), (.maskControl, 0x01), (.maskAlternate, 0x20), (.maskCommand, 0x08)]
func keyboardEvent(_ e: KeyEventSpec, hid: Bool) -> CGEvent? {
    let ev = CGEvent(keyboardEventSource: hid ? hidSource : source, virtualKey: e.code, keyDown: e.down)
    if e.modifier { ev?.type = .flagsChanged }
    var raw = e.flags.rawValue
    for (mask, bit) in DEVICE_BITS where e.flags.contains(mask) { raw |= bit }
    ev?.flags = CGEventFlags(rawValue: raw)
    if e.isRepeat { ev?.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
    return ev
}
// Hardware events reach whatever the system routes them to, so a key script posted that way may not hold ⌘ or Ctrl:
// those would reach system-wide shortcuts (Spotlight, lock screen, Force Quit) that no front-app check can see.
func checkHardwareScript(_ script: [KeyStep]) throws {
    for (i, step) in script.enumerated() {
        let k: ScriptKey
        switch step { case .down(let key), .tap(let key): k = key; default: continue }
        if !k.flags.union(k.modifier).intersection([.maskCommand, .maskControl]).isEmpty {
            throw Failure("Step \(i + 1): auto_repeat scripts can't use ⌘ or Ctrl, which reach system-wide shortcuts as hardware events. Use foreground instead.")
        }
    }
}
// Keys down in the system's own state during a hardware script, released if the server is stopped by a signal
// meanwhile, so the user's keyboard isn't left with Shift held.
private struct HidState {
    var held: [CGKeyCode: Bool] = [:] // code → is a modifier
    var signalSources: [SignalSource] = []
}
private struct SignalSource: @unchecked Sendable { let source: DispatchSourceSignal } // kept alive, never touched again
private let hidState = Locked(HidState())
private func trackHardware(_ e: KeyEventSpec) {
    hidState.withLock { st in
        if st.signalSources.isEmpty {
            for sig in [SIGINT, SIGTERM, SIGHUP] {
                signal(sig, SIG_IGN)
                let s = DispatchSource.makeSignalSource(signal: sig, queue: .global())
                s.setEventHandler { releaseHardwareKeys(); signal(sig, SIG_DFL); raise(sig) }
                s.resume()
                st.signalSources.append(SignalSource(source: s))
            }
        }
        if e.down { st.held[e.code] = e.modifier } else { st.held[e.code] = nil }
    }
}
private func releaseHardwareKeys() {
    hidState.withLock { st in
        for (code, modifier) in st.held { keyboardEvent(KeyEventSpec(code: code, down: false, flags: [], modifier: modifier), hid: true)?.post(tap: .cghidEventTap) }
        st.held = [:]
    }
}

/// press_key with steps. In the background, events go to the app's process like other keys. `foreground` brings the
/// app forward for the script (apps that drop keys while inactive). `autoRepeat` also sends the system's key repeats
/// while a key is held: those are dropped unless the key is down in the system's own state, so that path posts every
/// event as a hardware event (HID tap), only while the app is in front, and stops (releasing everything) if it isn't.
func keyScript(_ c: Context, _ lines: [String], foreground: Bool, autoRepeat: Bool) throws -> String {
    let script = try parseKeyScript(lines)
    if autoRepeat { try checkHardwareScript(script) }
    let pid = c.app.processIdentifier, name = c.app.localizedName ?? "The app", forward = foreground || autoRepeat
    func run() throws -> [String] {
        try runKeyScript(script, repeats: autoRepeat ? .system : nil,
            check: { _ in
                guard !screenLocked() else { throw Failure(SCREEN_LOCKED) }
                guard !c.app.isTerminated else { throw Failure("\(name) quit.") }
                if forward && NSWorkspace.shared.frontmostApplication?.processIdentifier != pid { throw Failure("\(name) is not in front.") }
            },
            emit: { e in
                guard let ev = keyboardEvent(e, hid: autoRepeat) else { throw Failure("Could not create a key event.") }
                guard autoRepeat else { post(ev, c); return }
                trackHardware(e)
                ev.post(tap: .cghidEventTap)
                // Checked again after a key-down: if another app came forward between the check and the post, stop now.
                if e.down && NSWorkspace.shared.frontmostApplication?.processIdentifier != pid { throw Failure("\(name) is not in front.") }
            },
            sleep: { usleep(useconds_t($0 * 1_000_000)) })
    }
    var released: [String] = []
    if forward { try withFocus(c) { released = try run() } } else { released = try run() }
    let steps = "Ran \(script.count) key step\(script.count == 1 ? "" : "s")"
    let how = autoRepeat ? " as hardware events with key repeat (the app came forward for them)" : foreground ? " (the app came forward for them)" : ""
    let end = released.isEmpty ? "" : " Released \(released.joined(separator: ", ")), still down at the end."
    return steps + how + "." + end
}
