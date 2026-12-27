import CryptoKit
import Foundation

/// Emparejamiento: la tele muestra un código de 6 caracteres y el iPhone
/// demuestra que lo conoce.
@MainActor
final class PairingSession {
    private let connection: FramedConnection
    private let identity: SecIdentity
    /// Entre el inicio y el resultado, para registrar un solo final.
    private var pending = false

    init(tv: SavedTV) throws {
        do { identity = try ClientIdentity.loadOrCreate() } catch {
            DiagnosticLog.shared.record(.pairingFailed(SafeError(error)))
            throw error
        }
        connection = FramedConnection(host: tv.host, port: tv.pairingPort, identity: identity, channel: .pairing)
    }

    /// Al terminar, la tele ya está mostrando el código.
    func start() async throws {
        pending = true
        DiagnosticLog.shared.record(.pairingStarted)
        do { try await requestCode() } catch { logFailure(error); throw error }
        DiagnosticLog.shared.record(.pairingCodeShown)
    }

    private func requestCode() async throws {
        try await connection.open()
        try await withDeadline(10, on: connection) {
            _ = try await exchange(expecting: 11) { m in
                m.message(10) { $0.string(1, "atvremote"); $0.string(2, "Control TV") }
            }
            let encoding: (inout ProtoWriter) -> Void = { $0.int(1, 3); $0.int(2, 6) } // hexadecimal, 6 símbolos
            _ = try await exchange(expecting: 20) { m in
                m.message(20) { $0.message(1, encoding); $0.int(3, 1) }
            }
            _ = try await exchange(expecting: 31) { m in
                m.message(30) { $0.message(1, encoding); $0.int(2, 1) }
            }
        }
    }

    /// Con `.wrongCode` la sesión sigue abierta y se puede reintentar.
    func finish(code: String) async throws {
        do { try await verify(code) } catch { logFailure(error); throw error }
        pending = false
        DiagnosticLog.shared.record(.paired)
    }

    private func verify(_ code: String) async throws {
        guard let mine = ClientIdentity.certificate(of: identity).flatMap(ClientIdentity.rsaNumbers),
              let theirs = connection.serverCertificate.flatMap(ClientIdentity.rsaNumbers) else {
            throw TVError.identity("claves")
        }
        guard let secret = Self.secret(code: code, client: mine, server: theirs) else { throw TVError.wrongCode }
        try await withDeadline(10, on: connection) {
            _ = try await exchange(expecting: 41) { m in m.message(40) { $0.data(1, secret) } }
        }
        connection.close()
    }

    func cancel() {
        if pending {
            pending = false
            DiagnosticLog.shared.record(.pairingCancelled)
        }
        connection.close()
    }

    private func logFailure(_ error: Error) {
        guard pending else { return }
        pending = (error as? TVError) == .wrongCode
        DiagnosticLog.shared.record(.pairingFailed(SafeError(error)))
    }

    /// SHA-256 de ambas claves públicas y los últimos 4 caracteres del código.
    /// Los primeros 2 tienen que coincidir con el primer byte del resultado.
    static func secret(code: String, client: (modulus: [UInt8], exponent: [UInt8]),
                       server: (modulus: [UInt8], exponent: [UInt8])) -> [UInt8]? {
        let characters = Array(code)
        guard characters.count == 6 else { return nil }
        let bytes = stride(from: 0, to: 6, by: 2).compactMap { UInt8(String(characters[$0...($0 + 1)]), radix: 16) }
        guard bytes.count == 3 else { return nil }
        let hash = Array(SHA256.hash(data: client.modulus + client.exponent + server.modulus + server.exponent + bytes[1...]))
        return hash[0] == bytes[0] ? hash : nil
    }

    private func exchange(expecting field: Int, _ build: (inout ProtoWriter) -> Void) async throws -> ProtoMessage {
        try await connection.send(ProtoWriter.build { m in
            m.int(1, 2)   // versión del protocolo
            m.int(2, 200) // estado OK
            build(&m)
        })
        guard let reply = ProtoMessage(try await connection.receive()) else { throw TVError.rejected }
        guard reply.int(2) == 200, reply.has(field) else {
            connection.close()
            throw reply.int(2) == 402 ? TVError.wrongCode : TVError.rejected
        }
        return reply
    }
}
