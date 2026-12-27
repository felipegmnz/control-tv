import Foundation
import Network

struct SavedTV: Codable, Equatable {
    var name: String
    var host: String
    /// Nombre en la red. Sirve para reencontrarla si el router le cambia la IP.
    var serviceName: String?
    var remotePort = 6466
    var pairingPort = 6467
}

/// Busca teles con Google TV o Android TV en el Wi-Fi.
@MainActor
final class Discovery: ObservableObject {
    nonisolated static let service = "_androidtvremote2._tcp"

    @Published private(set) var names: [String] = []
    @Published private(set) var denied = false
    private var browser: NWBrowser?

    func start() {
        stop()
        let browser = NWBrowser(for: .bonjour(type: Self.service, domain: nil), using: NWParameters())
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let names = results.compactMap { result -> String? in
                if case .service(let name, _, _, _) = result.endpoint { return name }
                return nil
            }
            Task { @MainActor in self?.names = Array(Set(names)).sorted() }
        }
        browser.stateUpdateHandler = { [weak self] state in
            var blocked = false
            // -65570: iOS no dio permiso de red local.
            if case .waiting(.dns(let code)) = state, code == -65570 { blocked = true }
            Task { @MainActor in self?.denied = blocked }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }

    /// IP actual de una tele a partir de su nombre en la red.
    nonisolated static func resolve(_ name: String, timeout: Double = 5) async throws -> String {
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let connection = NWConnection(
            to: .service(name: name, type: service, domain: "local.", interface: nil), using: parameters)
        let queue = DispatchQueue(label: "tv.resolve")
        defer { connection.cancel() }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            let once = Once(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case .hostPort(let host, _)? = connection.currentPath?.remoteEndpoint {
                        // "192.168.0.10%en0" → sin la interfaz
                        once.finish(.success(String("\(host)".prefix { $0 != "%" })))
                    } else {
                        once.finish(.failure(TVError.timeout))
                    }
                case .failed: once.finish(.failure(TVError.timeout))
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) { once.finish(.failure(TVError.timeout)) }
            connection.start(queue: queue)
        }
    }
}
