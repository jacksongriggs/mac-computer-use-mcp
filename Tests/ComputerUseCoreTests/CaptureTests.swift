import ApplicationServices
import XCTest
@testable import ComputerUseCore

final class CaptureTests: XCTestCase {
    let editor = CGRect(x: 1052, y: 275, width: 1044, height: 836)

    func testMainStagePanelWhenActiveAndInactive() {
        for layer in [3, 0] {
            let frames = [CGRect(x: 0, y: 0, width: 415, height: 109),
                          CGRect(x: 589, y: 360, width: 1044, height: 836), editor]
            let ranked = frames.enumerated().compactMap { i, frame in
                captureDistance(frame: frame, title: nil, layer: i == 0 ? 0 : layer,
                                target: editor, targetTitle: "Instrument").map { (i, $0) }
            }
            XCTAssertEqual(ranked.min { $0.1 < $1.1 }?.0, 2)
        }
    }

    func testOrdinaryWindowsRetainTitlePreference() throws {
        let same = try XCTUnwrap(captureDistance(frame: editor.offsetBy(dx: 5, dy: 0), title: "Editor",
                                                 layer: 0, target: editor, targetTitle: "Editor"))
        let other = try XCTUnwrap(captureDistance(frame: editor.offsetBy(dx: 1, dy: 0), title: "Other",
                                                  layer: 0, target: editor, targetTitle: "Editor"))
        XCTAssertLessThan(same, other)
    }

    func testOverlappingWindowHitMustBelongToCurrentTree() {
        let session = AppSession()
        let old = AXUIElementCreateApplication(1)
        let selected = AXUIElementCreateApplication(getpid())
        session.ids = [Key(el: old): 0, Key(el: selected): 1]
        session.elements = [1: selected]
        XCTAssertFalse(session.containsCurrentElement(old))
        XCTAssertTrue(session.containsCurrentElement(selected))
    }

    func testUnrelatedPanelsAndMenusAreExcluded() {
        for layer in [3, 101] {
            XCTAssertNil(captureDistance(frame: editor.offsetBy(dx: 100, dy: 0), title: "Same",
                                         layer: layer, target: editor, targetTitle: "Same"))
        }
    }
}

final class AudioUnitWindowTests: XCTestCase {
    let panel = CGRect(x: 1052, y: 275, width: 1044, height: 836)
    let view = CGRect(x: 1054, y: 378, width: 1040, height: 692)
    let card = CGPoint(x: 1251, y: 622)

    func testMatchNeedsBothServiceAndExactView() {
        let windows = [AudioUnitWindow(pid: 9, id: 1, bounds: view),
                       AudioUnitWindow(pid: 7, id: 2, bounds: view.offsetBy(dx: -463, dy: 85)),
                       AudioUnitWindow(pid: 7, id: 3, bounds: view)]
        XCTAssertEqual(AudioUnitWindow.match(in: windows, pid: 7, view: view, panel: panel, point: card)?.id, 3)
        XCTAssertNil(AudioUnitWindow.match(in: Array(windows.prefix(2)), pid: 7, view: view, panel: panel, point: card))
    }

    func testToolbarAndAmbiguousOrStaleViewsStayWithHost() {
        let window = AudioUnitWindow(pid: 7, id: 1, bounds: view)
        XCTAssertNil(AudioUnitWindow.match(in: [window], pid: 7, view: view, panel: panel,
                                          point: CGPoint(x: 1251, y: 310)))
        XCTAssertNil(AudioUnitWindow.match(in: [window, window], pid: 7, view: view, panel: panel, point: card))
        XCTAssertNil(AudioUnitWindow.match(in: [window], pid: 7, view: view,
                                          panel: panel.offsetBy(dx: 10, dy: 0), point: card))
    }
}
