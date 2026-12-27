import Network
import XCTest
@testable import ControlTV

/// El registro por sí solo. Los flujos reales contra la tele simulada están en ControlTVTests.
final class DiagnosticLogTests: XCTestCase {
    private var file: URL!

    override func setUp() {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/log.jsonl")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    func testKeepsEventsAfterRestart() throws {
        let start = Date.now
        let log = DiagnosticLog(file: file)
        log.record(.searchFound(count: 2))
        log.record(.orderSent(.key(.volumeUp)), origin: .widget)

        let reopened = DiagnosticLog(file: file)
        XCTAssertEqual(reopened.entries.map(\.text), ["Teles encontradas: 2", "Subir volumen: enviada"])
        XCTAssertEqual(reopened.entries.map(\.category), [.search, .key])
        XCTAssertEqual(reopened.entries.map(\.origin), [.app, .widget])
        let date = try XCTUnwrap(reopened.entries.first?.date)
        XCTAssertEqual(date.timeIntervalSince(start), 0, accuracy: 5)
    }

    func testExportHasTimestampAndWidgetMark() throws {
        let log = DiagnosticLog(file: file)
        log.record(.orderReceived(.key(.mute)), origin: .widget)
        log.record(.state(.connected))
        let lines = try String(contentsOf: log.export(), encoding: .utf8).split(separator: "\n").map(String.init)
        let stamp = #"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3} \S+ "#
        XCTAssertNotNil(lines[1].range(of: stamp + #"\[Tecla\] \[Widget\] Silenciar: recibida$"#, options: .regularExpression))
        XCTAssertNotNil(lines[2].range(of: stamp + #"\[Conexión\] Conectada$"#, options: .regularExpression))
    }

    func testDropsOldEventsAndSkipsDamagedLines() throws {
        let log = DiagnosticLog(file: file)
        for count in 0...(DiagnosticLog.limit * 2) { log.record(.searchFound(count: count)) }
        XCTAssertEqual(log.entries.count, DiagnosticLog.limit)
        XCTAssertEqual(log.entries.last?.text, "Teles encontradas: \(DiagnosticLog.limit * 2)")

        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"date\":\n".utf8))
        try handle.close()
        XCTAssertEqual(DiagnosticLog(file: file).entries.map(\.text), log.entries.map(\.text))
    }

    func testRecordsFromSeveralThreads() {
        let log = DiagnosticLog(file: file)
        DispatchQueue.concurrentPerform(iterations: 200) { log.record(.searchFound(count: $0)) }
        XCTAssertEqual(log.entries.count, 200)
        XCTAssertEqual(DiagnosticLog(file: file).entries.count, 200)
    }

    func testErrorsLoseTheirFreeText() {
        let secret = "A1B2C3"
        let errors: [Error] = [
            TVError.unreachable(secret), TVError.identity(secret),
            NSError(domain: secret, code: 1, userInfo: [NSLocalizedDescriptionKey: secret]),
        ]
        let log = DiagnosticLog(file: file)
        for error in errors {
            log.record(.pairingFailed(SafeError(error)))
            log.record(.connectionFailed(SafeError(error)))
            log.record(.orderFailed(.text, SafeError(error)))
        }
        XCTAssertEqual(log.entries.count, 9)
        XCTAssertFalse(log.text.contains(secret), log.text)
    }

    func testSystemErrorsKeepTheirCode() {
        let tls = SafeError(NWError.tls(-9825))
        XCTAssertTrue(tls.isTLS)
        XCTAssertTrue(tls.text.contains("-9825"), tls.text)
        let refused = SafeError(NWError.posix(.ECONNREFUSED))
        XCTAssertFalse(refused.isTLS)
        XCTAssertTrue(refused.text.contains("(red \(POSIXErrorCode.ECONNREFUSED.rawValue))"), refused.text)
        XCTAssertEqual(DiagnosticLog.Event.transportFailed(.control, tls).category, .tls)
        XCTAssertEqual(DiagnosticLog.Event.transportFailed(.control, refused).category, .connection)
    }

    func testOnlyRealAddressesAndKnownAppsAreNamed() {
        XCTAssertEqual(NumericIP("192.168.0.10")?.text, "192.168.0.10")
        XCTAssertEqual(NumericIP("fe80::1")?.text, "fe80::1")
        for other in ["A1B2C3", "123456", "mi clave", "1.2.3", "1.2.3.4.5", "1.2.3.999", ""] {
            XCTAssertNil(NumericIP(other), other)
        }
        XCTAssertEqual(KnownApp(link: "https://www.youtube.com")?.name, "YouTube")
        XCTAssertNil(KnownApp(link: "https://www.youtube.com/results?search_query=privado"))
    }
}
