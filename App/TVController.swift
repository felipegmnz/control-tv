import Foundation

/// Punto único para hablar con la tele. Lo usan la app y los botones del widget.
@MainActor
final class TVController: ObservableObject {
    static let shared = TVController()

    enum Status: Equatable {
        case noTV, connecting, connected, offline(String), needsPairing

        var logged: DiagnosticLog.ConnectionState {
            switch self {
            case .noTV: .noTV
            case .connecting: .connecting
            case .connected: .connected
            case .offline: .offline
            case .needsPairing: .needsPairing
            }
        }
    }

    @Published private(set) var status: Status = .noTV {
        didSet { if status != oldValue { DiagnosticLog.shared.record(.state(status.logged)) } }
    }
    @Published private(set) var tv: SavedTV?
    @Published private(set) var volume: VolumeInfo?
    @Published private(set) var isOn = true

    private var session: RemoteSession?
    private var connecting: Task<RemoteSession, Error>?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "tv"), let saved = try? JSONDecoder().decode(SavedTV.self, from: data) {
            tv = saved
            status = .connecting
        }
    }

    func save(_ newTV: SavedTV) {
        disconnect()
        tv = newTV
        status = .connecting
        defaults.set(try? JSONEncoder().encode(newTV), forKey: "tv")
    }

    func forget() {
        disconnect()
        tv = nil
        status = .noTV
        defaults.removeObject(forKey: "tv")
    }

    func connect() async { _ = try? await activeSession() }

    func press(_ key: RemoteKey, from origin: DiagnosticLog.Origin = .app) async throws {
        try await logged(.key(key), origin) { try await $0.press(key) }
    }
    func launch(_ link: String, from origin: DiagnosticLog.Origin = .app) async throws {
        try await logged(.app(KnownApp(link: link)), origin) { try await $0.launch(link) }
    }
    func write(_ text: String) async throws { try await logged(.text, .app) { try await $0.write(text) } }

    private func logged(_ order: DiagnosticLog.Order, _ origin: DiagnosticLog.Origin,
                        _ operation: (RemoteSession) async throws -> Void) async throws {
        // iOS puede cortar la app en segundo plano: así queda constancia de que la orden llegó.
        if origin == .widget { DiagnosticLog.shared.record(.orderReceived(order), origin: origin) }
        do { try await perform(operation) } catch {
            DiagnosticLog.shared.record(.orderFailed(order, SafeError(error)), origin: origin)
            throw error
        }
        DiagnosticLog.shared.record(.orderSent(order), origin: origin)
    }

    private func disconnect() {
        connecting?.cancel()
        connecting = nil
        session?.onClose = nil
        session?.close()
        session = nil
        volume = nil
    }

    /// Si la conexión se había caído sin aviso, reconecta y reintenta una vez.
    private func perform(_ operation: (RemoteSession) async throws -> Void) async throws {
        let current = try await activeSession()
        do { try await operation(current) } catch {
            DiagnosticLog.shared.record(.retrying(SafeError(error)))
            current.close()
            if session === current { session = nil }
            try await operation(try await activeSession())
        }
    }

    private func activeSession() async throws -> RemoteSession {
        if let session, session.isAlive { return session }
        if let connecting { return try await connecting.value }
        guard let tv else { throw TVError.noTV }
        session?.onClose = nil
        session?.close()
        session = nil
        status = .connecting
        let task = Task { try await open(tv) }
        connecting = task
        do {
            let opened = try await task.value
            if connecting == task { connecting = nil }
            guard self.tv?.name == tv.name else { opened.close(); throw TVError.closed }
            session = opened
            status = .connected
            return opened
        } catch {
            if connecting == task {
                connecting = nil
                DiagnosticLog.shared.record(.connectionFailed(SafeError(error)))
                status = (error as? TVError) == .notPaired ? .needsPairing : .offline(error.localizedDescription)
            }
            throw error
        }
    }

    private func open(_ tv: SavedTV) async throws -> RemoteSession {
        do { return try await start(tv) } catch {
            guard (error as? TVError) != .notPaired, let name = tv.serviceName,
                  let host = try? await Discovery.resolve(name), host != tv.host, self.tv == tv else { throw error }
            var moved = tv
            moved.host = host
            self.tv = moved
            defaults.set(try? JSONEncoder().encode(moved), forKey: "tv")
            return try await start(moved)
        }
    }

    private func start(_ tv: SavedTV) async throws -> RemoteSession {
        let new = try RemoteSession(tv: tv)
        new.onVolume = { [weak self] in self?.volume = $0 }
        new.onPower = { [weak self] in self?.isOn = $0 }
        new.onClose = { [weak self, weak new] in
            guard let self, let new, self.session === new else { return }
            self.session = nil
            DiagnosticLog.shared.record(.connectionLost)
            self.status = .offline("Se cortó la conexión.")
        }
        do { try await new.start() } catch { new.close(); throw error }
        return new
    }

    #if DEBUG
    /// Estado de muestra para las capturas de pantalla.
    func showDemo() {
        tv = SavedTV(name: "Tele del living", host: "192.168.0.10")
        status = .connected
        volume = VolumeInfo(level: 18, max: 100, muted: false)
    }
    #endif
}
