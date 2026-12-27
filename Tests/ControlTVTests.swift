import SwiftUI
import XCTest
@testable import ControlTV

/// Corre contra tools/mock_tv.py, una tele simulada en la misma Mac.
@MainActor
final class ControlTVTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/tmp/mock_tv")
    private let tv = SavedTV(name: "Simulada", host: "127.0.0.1", remotePort: 16466, pairingPort: 16467)

    private func events() -> [String] {
        ((try? String(contentsOf: folder.appendingPathComponent("events.txt"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    private func waitForEvent(_ event: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<50 {
            if events().contains(event) { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("no llegó \(event): \(events())", file: file, line: line)
    }

    private func controller() -> TVController {
        let name = "test-\(UUID().uuidString)"
        return TVController(defaults: UserDefaults(suiteName: name)!)
    }

    func test1_unpairedPhoneIsRejected() async throws {
        let c = controller()
        c.save(tv)
        await c.connect()
        XCTAssertEqual(c.status, .needsPairing)
    }

    func test2_pairWithWrongThenRightCode() async throws {
        let session = try PairingSession(tv: tv)
        try await session.start()
        let code = try String(contentsOf: folder.appendingPathComponent("code.txt"), encoding: .utf8)
        let first = UInt8(code.prefix(2), radix: 16)!
        let wrong = String(format: "%02X", first ^ 0xFF) + code.dropFirst(2)
        do {
            try await session.finish(code: wrong)
            XCTFail("aceptó un código equivocado")
        } catch { XCTAssertEqual(error as? TVError, .wrongCode) }
        try await session.finish(code: code)
        try await waitForEvent("paired")
    }

    func test3_keysTextAndApps() async throws {
        let c = controller()
        c.save(tv)
        await c.connect()
        XCTAssertEqual(c.status, .connected)
        try await c.press(.volumeUp)
        try await c.press(.home)
        try await c.write("Ñandú 1")
        try await c.launch("https://www.youtube.com")
        try await waitForEvent("key 24 3")
        try await waitForEvent("key 3 3")
        try await waitForEvent("text 7 9 Ñandú 1")
        try await waitForEvent("link https://www.youtube.com")
        XCTAssertEqual(c.volume, VolumeInfo(level: 18, max: 100, muted: false))
        try await waitForEvent("pong 42")
    }

    func test4_reconnectsWhenTheTVDropsTheLink() async throws {
        let c = controller()
        c.save(tv)
        await c.connect()
        try await c.press(.input) // la tele simulada corta al recibir esta tecla
        try await Task.sleep(for: .milliseconds(600))
        try await c.press(.mute)
        try await waitForEvent("key 164 3")
        XCTAssertEqual(c.status, .connected)
    }

    func test5_widgetSnapshots() throws {
        let sizes: [(WidgetSize, CGFloat, CGFloat, String)] =
            [(.small, 158, 158, "small"), (.medium, 338, 158, "medium"), (.large, 338, 354, "large")]
        for (size, width, height, name) in sizes {
            let view = RemoteWidgetView(size: size).padding(12).frame(width: width, height: height)
                .background(Palette.ground, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            let data = try XCTUnwrap(renderer.uiImage?.pngData())
            try data.write(to: folder.appendingPathComponent("widget-\(name).png"))
        }
    }
}
