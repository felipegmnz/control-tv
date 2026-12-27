import Foundation

struct VolumeInfo: Equatable {
    var level: Int
    var max: Int
    var muted: Bool
}

/// Una conexión abierta con la tele, lista para mandar teclas.
@MainActor
final class RemoteSession {
    var onVolume: ((VolumeInfo) -> Void)?
    var onPower: ((Bool) -> Void)?
    var onClose: (() -> Void)?

    private let connection: FramedConnection
    private var ready: CheckedContinuation<Void, Error>?
    private var isReady = false
    private var failure: Error?
    private var gotMessage = false
    private var lastMessage = Date.now
    private var imeCounter = 0
    private var fieldCounter = 0
    // PING | KEY | IME | POWER | VOLUME | APP_LINK
    private var features = 1 | 2 | 4 | 32 | 64 | 512

    init(tv: SavedTV) throws {
        connection = FramedConnection(host: tv.host, port: tv.remotePort, identity: try ClientIdentity.loadOrCreate(),
                                      channel: .control)
    }

    /// La tele manda un ping cada 5 s: si hace rato que no llega nada, la conexión
    /// murió (por ejemplo, mientras la app estaba suspendida).
    var isAlive: Bool { isReady && failure == nil && Date.now.timeIntervalSince(lastMessage) < 12 }

    func start() async throws {
        try await connection.open()
        Task { await readLoop() }
        try await withDeadline(8, on: connection) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if let failure { continuation.resume(throwing: failure) }
                else if isReady { continuation.resume() }
                else { ready = continuation }
            }
        }
    }

    func close() { connection.close() }

    func press(_ key: RemoteKey) async throws {
        try await connection.send(ProtoWriter.build { m in
            m.message(10) { $0.int(1, key.rawValue); $0.int(2, 3) } // 3 = toque corto
        })
    }

    func launch(_ link: String) async throws {
        try await connection.send(ProtoWriter.build { m in m.message(90) { $0.string(1, link) } })
    }

    func write(_ text: String) async throws {
        let length = text.utf16.count
        let ime = imeCounter, field = fieldCounter
        try await connection.send(ProtoWriter.build { m in
            m.message(21) { edit in
                edit.int(1, ime)
                edit.int(2, field)
                edit.message(3) { info in
                    info.int(1, 1)
                    info.message(2) { $0.int(1, length); $0.int(2, length); $0.string(3, text) }
                }
            }
        })
    }

    private func readLoop() async {
        do {
            while true {
                let bytes = try await connection.receive()
                gotMessage = true
                lastMessage = .now
                if let message = ProtoMessage(bytes) { try await handle(message) }
            }
        } catch {
            // Si corta antes de decir nada, es que no reconoció el certificado.
            let unrecognized = !gotMessage && (error as? TVError) == .closed
            if unrecognized { DiagnosticLog.shared.record(.certificateNotRecognized) }
            let reason = unrecognized ? TVError.notPaired : error
            failure = reason
            connection.close()
            ready?.resume(throwing: reason)
            ready = nil
            onClose?()
        }
    }

    private func handle(_ message: ProtoMessage) async throws {
        if let configure = message.message(1) {
            features &= configure.int(1)
            let active = features
            try await connection.send(ProtoWriter.build { m in
                m.message(1) { c in
                    c.int(1, active)
                    c.message(2) { d in
                        d.int(3, 1); d.string(4, "1"); d.string(5, "atvremote"); d.string(6, "1.0.0")
                    }
                }
            })
        } else if message.has(2) {
            let active = features
            try await connection.send(ProtoWriter.build { m in m.message(2) { $0.int(1, active) } })
        } else if let ping = message.message(8) {
            try await connection.send(ProtoWriter.build { m in m.message(9) { $0.int(1, ping.int(1)) } })
        } else if let focus = message.message(20) {
            imeCounter = focus.message(1)?.int(1) ?? 0
            fieldCounter = focus.message(2)?.int(1) ?? 0
        } else if let show = message.message(22) {
            if let status = show.message(2) { fieldCounter = status.int(1) }
        } else if let edit = message.message(21) {
            if imeCounter == 0 { imeCounter = edit.int(1) }
            if fieldCounter == 0 { fieldCounter = edit.int(2) }
        } else if let start = message.message(40) {
            isReady = true
            ready?.resume()
            ready = nil
            onPower?(start.int(1) != 0)
        } else if let volume = message.message(50) {
            onVolume?(VolumeInfo(level: volume.int(7), max: volume.int(6), muted: volume.int(8) != 0))
        }
    }
}
