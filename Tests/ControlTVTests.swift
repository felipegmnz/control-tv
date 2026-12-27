import Security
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

    private func logged(since start: Date) -> [DiagnosticLog.Entry] {
        DiagnosticLog.shared.entries.filter { $0.date >= start }
    }

    /// Busca en lo que se comparte, que es todo lo que se guarda.
    private func assertNotLogged(_ secrets: [String], file: StaticString = #filePath, line: UInt = #line) {
        let text = DiagnosticLog.shared.text
        for secret in secrets where text.localizedCaseInsensitiveContains(secret) {
            XCTFail("el registro contiene un dato privado", file: file, line: line)
        }
    }

    func test1_unpairedPhoneIsRejected() async throws {
        let c = controller()
        c.save(tv)
        await c.connect()
        XCTAssertEqual(c.status, .needsPairing)
    }

    func test1b_unpairedRejectionIsLoggedAsTLS() async throws {
        let start = Date.now
        let c = controller()
        c.save(tv)
        await c.connect()
        let new = logged(since: start)
        XCTAssertTrue(new.contains { $0.text == "Abriendo 127.0.0.1 (control)" && $0.category == .address }, "\(new)")
        XCTAssertTrue(new.contains { $0.category == .tls && !$0.text.hasPrefix("Conexión segura") }, "\(new)")
        XCTAssertTrue(new.contains { $0.text == "Sin emparejar" && $0.category == .connection }, "\(new)")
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

    func test6_pairingNeverLogsCodesKeysOrCertificates() async throws {
        let start = Date.now
        let session = try PairingSession(tv: tv)
        try await session.start()
        let code = try String(contentsOf: folder.appendingPathComponent("code.txt"), encoding: .utf8)
        let wrong = String(format: "%02X", UInt8(code.prefix(2), radix: 16)! ^ 0xFF) + code.dropFirst(2)
        do {
            try await session.finish(code: wrong)
            XCTFail("aceptó un código equivocado")
        } catch { XCTAssertEqual(error as? TVError, .wrongCode) }
        try await session.finish(code: code)

        let new = logged(since: start).filter { $0.category == .pairing }.map(\.text)
        XCTAssertEqual(new, [
            "Emparejamiento iniciado", "La tele está mostrando el código",
            "El emparejamiento falló. El código no coincide. Revisalo en la pantalla de la tele.",
            "Emparejamiento completado",
        ])
        assertNotLogged([code, wrong])

        let identity = try ClientIdentity.loadOrCreate()
        var key: SecKey?
        SecIdentityCopyPrivateKey(identity, &key)
        let privateKey = try XCTUnwrap(SecKeyCopyExternalRepresentation(try XCTUnwrap(key), nil) as Data?)
        let certificate = SecCertificateCopyData(try XCTUnwrap(ClientIdentity.certificate(of: identity))) as Data
        for data in [privateKey, certificate] {
            // Pedazos cortos, para detectar también un volcado parcial.
            let pieces = stride(from: 0, to: data.count - 12, by: 12).map { data.subdata(in: $0..<($0 + 12)) }
            assertNotLogged(pieces.map { $0.base64EncodedString() })
            assertNotLogged(pieces.map { $0.map { String(format: "%02x", $0) }.joined() })
        }
    }

    func test7_typedTextIsNeverLogged() async throws {
        let start = Date.now
        let c = controller()
        c.save(tv)
        await c.connect()
        try await Task.sleep(for: .milliseconds(300)) // la tele avisa qué campo está activo después de conectar
        try await c.write("Clave Ñandú 7391")
        try await waitForEvent("text 7 9 Clave Ñandú 7391")

        // También cuando el envío falla.
        let missing = controller()
        missing.save(SavedTV(name: "Apagada", host: "127.0.0.1", remotePort: 1))
        do {
            try await missing.write("Clave Ñandú 7391")
            XCTFail("mandó texto sin tele")
        } catch {}

        // Y si alguien escribe otra cosa en el campo de la IP.
        let mistyped = controller()
        mistyped.save(SavedTV(name: "Mi tele", host: "frase-privada.invalid"))
        await mistyped.connect()

        let new = logged(since: start)
        XCTAssertTrue(new.contains { $0.text == "Texto (contenido oculto): enviada" }, "\(new)")
        XCTAssertTrue(new.contains { $0.text.hasPrefix("Texto (contenido oculto): no se envió") }, "\(new)")
        XCTAssertTrue(new.contains { $0.text.contains(NumericIP.hidden) }, "\(new)")
        assertNotLogged(["Clave", "Ñandú", "7391", "frase", "privada"])
    }

    func test8_widgetOrdersAreLogged() async throws {
        let start = Date.now
        TVController.shared.save(tv)
        defer { TVController.shared.forget() }
        _ = try await PressKeyIntent(.channelUp).perform()
        var unknown = LaunchAppIntent()
        unknown.link = "https://x.test/busqueda-privada"
        _ = try await unknown.perform()
        try await waitForEvent("key 166 3")

        let new = logged(since: start).filter { $0.origin == .widget }.map(\.text)
        XCTAssertEqual(new, ["Canal siguiente: recibida", "Canal siguiente: enviada",
                             "Otro enlace: recibida", "Otro enlace: enviada"])
        assertNotLogged(["busqueda-privada"])
    }
}
