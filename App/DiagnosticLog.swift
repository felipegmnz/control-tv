import Combine
import Foundation
import Network
import Security

/// Registro de lo que pasa entre el iPhone y la tele, para la pantalla Diagnóstico.
///
/// Solo acepta eventos tipados: ninguno recibe texto libre, así que no hay forma de
/// pasarle el código de emparejamiento, claves, certificados ni lo que se escribe.
/// Vive en el almacenamiento de la app; las órdenes del widget también se ejecutan
/// en este proceso (ver `Shared/Intents.swift`), por eso alcanza sin App Group.
final class DiagnosticLog: ObservableObject, @unchecked Sendable {
    static let shared = DiagnosticLog(file: URL.applicationSupportDirectory.appendingPathComponent("diagnostico.jsonl"))
    /// Se guardan como mínimo estos últimos eventos y como máximo el doble.
    static let limit = 500

    let objectWillChange = ObservableObjectPublisher()
    private let file: URL
    private let lock = NSLock()
    private var stored: [Entry]

    var entries: [Entry] { lock.withLock { stored } }

    init(file: URL) {
        self.file = file
        let lines = ((try? Data(contentsOf: file)) ?? Data()).split(separator: 0x0A)
        stored = lines.compactMap { try? JSONDecoder().decode(Entry.self, from: Data($0)) }
    }

    /// Se puede llamar desde cualquier hilo. Escribe en el momento porque iOS puede
    /// suspender la app apenas termina una orden del widget.
    func record(_ event: Event, origin: Origin = .app) {
        lock.withLock {
            let entry = Entry(event, origin: origin)
            stored.append(entry)
            if stored.count > Self.limit * 2 {
                stored.removeFirst(stored.count - Self.limit)
                rewrite()
            } else {
                append(entry)
            }
        }
        DispatchQueue.main.async { self.objectWillChange.send() }
    }

    /// El registro completo como texto, del más viejo al más nuevo.
    var text: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let header = "Control TV \(version), iOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        return ([header, ""] + entries.map(\.line)).joined(separator: "\n") + "\n"
    }

    /// Archivo temporal con el registro, para la hoja de compartir.
    func export() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("control-tv-diagnostico.txt")
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }

    private static func encode(_ entry: Entry) -> Data {
        guard let data = try? JSONEncoder().encode(entry) else { return Data() }
        return data + Data([0x0A])
    }

    private func append(_ entry: Entry) {
        guard let handle = try? FileHandle(forWritingTo: file) else { return rewrite() }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Self.encode(entry))
    }

    private func rewrite() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = stored.reduce(into: Data()) { $0.append(Self.encode($1)) }
        try? data.write(to: file, options: .atomic)
    }
}

// MARK: Eventos

extension DiagnosticLog {
    enum Origin: String, Codable { case app, widget }

    enum Category: String, Codable {
        case search = "Búsqueda", address = "IP", connection = "Conexión", tls = "TLS"
        case pairing = "Emparejamiento", key = "Tecla", app = "App", text = "Texto"
    }

    enum Channel: String { case control, pairing = "emparejamiento" }

    enum ConnectionState: String {
        case noTV = "Sin tele elegida", connecting = "Conectando", connected = "Conectada"
        case offline = "Sin conexión", needsPairing = "Sin emparejar"
    }

    /// Lo que se le pide a la tele. El texto escrito no lleva contenido ni largo.
    enum Order {
        case key(RemoteKey), app(KnownApp?), text

        var category: Category {
            switch self {
            case .key: .key
            case .app: .app
            case .text: .text
            }
        }

        var name: String {
            switch self {
            case .key(let key): key.label
            case .app(let app): app?.name ?? "Otro enlace"
            case .text: "Texto (contenido oculto)"
            }
        }
    }

    enum Event {
        case searchStarted, searchFound(count: Int), searchFailed(SafeError)
        case addressResolved(NumericIP?), addressFailed(SafeError), connecting(Channel, NumericIP?)
        case state(ConnectionState), connectionFailed(SafeError), connectionLost, retrying(SafeError)
        case secured(Channel), transportFailed(Channel, SafeError), certificateNotRecognized
        case identityCreated, keychainFailed(OSStatus)
        case pairingStarted, pairingCodeShown, paired, pairingCancelled, pairingFailed(SafeError)
        case orderReceived(Order), orderSent(Order), orderFailed(Order, SafeError)

        var category: Category {
            switch self {
            case .searchStarted, .searchFound, .searchFailed: .search
            case .addressResolved, .addressFailed, .connecting: .address
            case .state, .connectionFailed, .connectionLost, .retrying: .connection
            case .transportFailed(_, let error): error.isTLS ? .tls : .connection
            case .secured, .certificateNotRecognized, .identityCreated, .keychainFailed: .tls
            case .pairingStarted, .pairingCodeShown, .paired, .pairingCancelled, .pairingFailed: .pairing
            case .orderReceived(let order), .orderSent(let order), .orderFailed(let order, _): order.category
            }
        }

        var text: String {
            switch self {
            case .searchStarted: "Buscando teles en el Wi-Fi"
            case .searchFound(let count): "Teles encontradas: \(count)"
            case .searchFailed(let error): "La búsqueda falló. \(error.text)"
            case .addressResolved(let ip): "La tele respondió en \(ip?.text ?? NumericIP.hidden)"
            case .addressFailed(let error): "No se pudo averiguar la IP. \(error.text)"
            case .connecting(let channel, let ip): "Abriendo \(ip?.text ?? NumericIP.hidden) (\(channel.rawValue))"
            case .state(let state): state.rawValue
            case .connectionFailed(let error): "No se pudo conectar. \(error.text)"
            case .connectionLost: "Se cortó la conexión con la tele"
            case .retrying(let error): "Reintentando la orden con otra conexión. \(error.text)"
            case .secured(let channel): "Conexión segura lista (\(channel.rawValue))"
            case .transportFailed(let channel, let error): "Error en \(channel.rawValue). \(error.text)"
            case .certificateNotRecognized: "La tele cortó sin responder: no reconoce el certificado de este iPhone"
            case .identityCreated: "Se creó un certificado nuevo para este iPhone"
            case .keychainFailed(let status): "El llavero de iOS dio un error (\(status))"
            case .pairingStarted: "Emparejamiento iniciado"
            case .pairingCodeShown: "La tele está mostrando el código"
            case .paired: "Emparejamiento completado"
            case .pairingCancelled: "Emparejamiento cancelado"
            case .pairingFailed(let error): "El emparejamiento falló. \(error.text)"
            case .orderReceived(let order): "\(order.name): recibida"
            case .orderSent(let order): "\(order.name): enviada"
            case .orderFailed(let order, let error): "\(order.name): no se envió. \(error.text)"
            }
        }
    }

    struct Entry: Codable, Identifiable {
        let id = UUID()
        let date: Date
        let origin: Origin
        let category: Category
        let text: String

        private enum CodingKeys: CodingKey { case date, origin, category, text }

        init(_ event: Event, origin: Origin) {
            date = .now
            self.origin = origin
            category = event.category
            text = event.text
        }

        var line: String {
            let source = origin == .widget ? " [Widget]" : ""
            return "\(Self.timestamp.string(from: date)) [\(category.rawValue)]\(source) \(text)"
        }

        private static let timestamp: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS ZZZZZ"
            return formatter
        }()
    }
}

// MARK: Datos que sí se pueden registrar

/// Una dirección IP de verdad. El campo de IP es texto libre: si tiene otra cosa, no se registra.
struct NumericIP {
    static let hidden = "una dirección que no es una IP"
    let text: String

    init?(_ host: String) {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        if parts.count == 4, octets.count == 4 {
            text = octets.map(String.init).joined(separator: ".")
        } else if host.contains(":"), let address = IPv6Address(host) {
            text = "\(address)"
        } else {
            return nil
        }
    }
}

/// Una app de la lista fija. Cualquier otro enlace no se registra.
struct KnownApp {
    let name: String

    init?(link: String) {
        guard let app = TVApp.all.first(where: { $0.link == link }) else { return nil }
        name = app.name
    }
}

/// Un error reducido a textos fijos y códigos del sistema. Descarta cualquier
/// descripción o detalle que venga adentro del error original.
struct SafeError {
    let text: String
    let isTLS: Bool

    init(_ error: Error) {
        var isTLS = false
        switch error {
        case let error as TVError:
            switch error {
            case .noTV, .notPaired, .wrongCode, .timeout, .closed, .rejected: text = error.localizedDescription
            case .unreachable: text = "No se pudo llegar a la tele."
            case .identity: text = "No se pudo preparar el certificado."
            }
        case let error as NWError:
            switch error {
            case .tls(let status):
                isTLS = true
                let detail = SecCopyErrorMessageString(status, nil) as String? ?? "Error TLS"
                text = "\(detail) (TLS \(status))"
            case .posix(let code): text = "\(String(cString: strerror(code.rawValue))) (red \(code.rawValue))"
            case .dns(-65570): text = "Falta el permiso de red local (DNS -65570)"
            case .dns(let code): text = "Error de búsqueda en la red (DNS \(code))"
            default: text = "Error de red desconocido."
            }
        case is CancellationError: text = "Cancelado."
        default: text = "Error inesperado."
        }
        self.isTLS = isTLS
    }
}
