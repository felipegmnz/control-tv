import Foundation
import Network
import Security

enum TVError: LocalizedError, Equatable {
    case noTV, notPaired, wrongCode, timeout, closed, rejected, unreachable(String), identity(String)

    var errorDescription: String? {
        switch self {
        case .noTV: "Todavía no elegiste una tele."
        case .notPaired: "La tele no reconoce este iPhone. Hay que emparejarlo."
        case .wrongCode: "El código no coincide. Revisalo en la pantalla de la tele."
        case .timeout: "La tele no respondió. Fijate que esté encendida y en el mismo Wi-Fi."
        case .closed: "La tele cerró la conexión."
        case .rejected: "La tele rechazó el emparejamiento. Probá de nuevo."
        case .unreachable(let why): "No pude llegar a la tele (\(why))."
        case .identity(let what): "No pude preparar el certificado (\(what))."
        }
    }
}

/// Conexión TLS que manda y recibe mensajes con su largo adelante (varint).
final class FramedConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "tv.connection")
    private var buffer: [UInt8] = []
    private let peer = Locked<SecCertificate?>(nil)
    private let address: NumericIP?
    private let errors: ErrorReporter

    var serverCertificate: SecCertificate? { peer.value }

    init(host: String, port: Int, identity: SecIdentity, channel: DiagnosticLog.Channel) {
        address = NumericIP(host)
        errors = ErrorReporter(channel: channel)
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        if let local = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(options, local)
            // La tele puede pedir el certificado sin nombrar un emisor conocido.
            sec_protocol_options_set_challenge_block(options, { _, complete in complete(local) }, queue)
        }
        // El certificado de la tele es autofirmado, así que ninguna autoridad lo avala.
        // Al emparejar, el código en pantalla se calcula con ambos certificados y lo verifica.
        sec_protocol_options_set_verify_block(options, { [peer] _, trust, complete in
            let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue()) as? [SecCertificate]
            peer.value = chain?.first
            complete(true)
        }, queue)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 6
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(integerLiteral: UInt16(port)),
                                  using: NWParameters(tls: tls, tcp: tcp))
    }

    func open(timeout: Double = 8) async throws {
        DiagnosticLog.shared.record(.connecting(errors.channel, address))
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = Once(continuation)
            let lastError = Locked(TVError.timeout)
            connection.stateUpdateHandler = { [errors] state in
                switch state {
                case .ready:
                    DiagnosticLog.shared.record(.secured(errors.channel))
                    once.finish(.success(()))
                case .failed(let error): once.finish(.failure(errors.translate(error)))
                case .cancelled: once.finish(.failure(lastError.value))
                case .waiting(let error):
                    // Mientras iOS muestra el permiso de red local también queda "waiting",
                    // por eso solo se corta enseguida si el error es definitivo.
                    lastError.value = errors.translate(error)
                    if case .posix(.ECONNREFUSED) = error { once.finish(.failure(lastError.value)) }
                    if lastError.value == .notPaired { once.finish(.failure(lastError.value)) }
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) { once.finish(.failure(lastError.value)) }
            connection.start(queue: queue)
        }
    }

    func send(_ message: [UInt8]) async throws {
        var frame = ProtoWriter()
        frame.rawVarint(UInt64(message.count))
        let data = Data(frame.bytes + message)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { [errors] error in
                if let error { continuation.resume(throwing: errors.translate(error)) } else { continuation.resume() }
            })
        }
    }

    /// Un mensaje completo. Llamar de a una lectura por vez.
    func receive() async throws -> [UInt8] {
        while true {
            var i = 0
            if let length = ProtoMessage.varint(buffer, &i) {
                guard length < 1_000_000 else { throw TVError.closed }
                let end = i + Int(length)
                if buffer.count >= end {
                    let message = Array(buffer[i..<end])
                    buffer.removeFirst(end)
                    return message
                }
            }
            buffer += try await chunk()
        }
    }

    func close() { connection.cancel() }

    private func chunk() async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [errors] data, _, _, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: [UInt8](data))
                } else if let error {
                    continuation.resume(throwing: errors.translate(error))
                } else {
                    continuation.resume(throwing: TVError.closed)
                }
            }
        }
    }
}

/// Pasa los errores del sistema a los de la app y registra cada uno una sola vez.
private struct ErrorReporter {
    let channel: DiagnosticLog.Channel
    private let last = Locked<NWError?>(nil)

    init(channel: DiagnosticLog.Channel) { self.channel = channel }

    func translate(_ error: NWError) -> TVError {
        // ECANCELED: la cerró la propia app.
        if error != .posix(.ECANCELED), error != last.value {
            last.value = error
            DiagnosticLog.shared.record(.transportFailed(channel, SafeError(error)))
        }
        switch error {
        case .tls: return .notPaired
        case .posix(.ETIMEDOUT): return .timeout
        case .posix(let code): return .unreachable(String(cString: strerror(code.rawValue)))
        default: return .unreachable("\(error)")
        }
    }
}

/// Corta la conexión si la operación tarda demasiado.
func withDeadline<T>(_ seconds: Double, on connection: FramedConnection,
                     _ operation: () async throws -> T) async throws -> T {
    let expired = Locked(false)
    let timer = Task {
        try await Task.sleep(for: .seconds(seconds))
        expired.value = true
        connection.close()
    }
    defer { timer.cancel() }
    do { return try await operation() } catch { throw expired.value ? TVError.timeout : error }
}

final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// Una continuación que responde una sola vez, aunque lleguen varios eventos.
final class Once<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    init(_ continuation: CheckedContinuation<Value, Error>) { self.continuation = continuation }
    /// true si esta fue la respuesta que valió.
    @discardableResult
    func finish(_ result: Result<Value, Error>) -> Bool {
        let pending = lock.withLock { () -> CheckedContinuation<Value, Error>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(with: result)
        return pending != nil
    }
}
