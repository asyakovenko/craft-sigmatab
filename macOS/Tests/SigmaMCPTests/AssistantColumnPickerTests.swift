import AppKit
import SigmaCore
import SwiftUI
import XCTest
@testable import CraftSigmaTab

@MainActor
final class AssistantColumnPickerTests: XCTestCase {
    func testMountedPickerClearsRemovedIDOnlyOnce() {
        _ = NSApplication.shared
        let first = Column(id: "C1", name: "Group", kind: .numeric, values: [.number(4)])
        let second = Column(id: "C2", name: "Group", kind: .text, values: [.text("A")])
        var id: String? = "C2"
        var writes = 0
        let binding = Binding(get: { id }, set: { id = $0; writes += 1 })
        func picker(_ columns: [Column]) -> AssistantColumnPicker {
            AssistantColumnPicker(title: "Подгруппы", selection: binding, candidates: columns)
        }
        let host = NSHostingView(rootView: picker([first, second]))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 120),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        host.rootView = picker([second, first])
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(id, "C2")
        XCTAssertEqual(writes, 0)
        host.rootView = picker([first])
        host.layoutSubtreeIfNeeded()
        XCTAssertNil(id)
        host.rootView = picker([first, second])
        host.layoutSubtreeIfNeeded()
        XCTAssertNil(id)
        XCTAssertEqual(writes, 1)
    }

    func testChangedCandidatesNeverSelectAnotherColumnWithTheSameName() {
        let response = Column(id: "C1", name: "Group", kind: .numeric, values: [.number(4)])
        let group = Column(id: "C2", name: "Group", kind: .text, values: [.text("A")])
        func selected(_ candidates: [Column]) -> String? {
            var id: String? = "C2"
            let binding = Binding(get: { id }, set: { id = $0 })
            let picker = AssistantColumnPicker(title: "Подгруппы", selection: binding, candidates: candidates)
            let displayed = picker.validSelection
            picker.clearInvalidSelection()
            XCTAssertEqual(id, displayed)
            return id
        }
        XCTAssertEqual(selected([response, group]), "C2")
        XCTAssertEqual(selected([group, response]), "C2")
        XCTAssertNil(selected([response]))
        XCTAssertNil(selected([]))
    }
}
