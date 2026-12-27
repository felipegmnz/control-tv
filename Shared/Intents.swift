import AppIntents

// LiveActivityIntent hace que iOS ejecute perform() en el proceso de la app
// (en segundo plano, sin abrirla), no en el de la extensión del widget. Así el
// widget usa la conexión, el certificado y el permiso de red local de la app.

struct PressKeyIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Tocar una tecla de la tele"
    static var isDiscoverable = false

    @Parameter(title: "Tecla") var code: Int

    init() {}
    init(_ key: RemoteKey) { code = key.rawValue }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        if let key = RemoteKey(rawValue: code) {
            try await TVController.shared.press(key, from: .widget)
        }
        #endif
        return .result()
    }
}

struct LaunchAppIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Abrir una app en la tele"
    static var isDiscoverable = false

    @Parameter(title: "Enlace") var link: String

    init() {}
    init(_ app: TVApp) { link = app.link }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        try await TVController.shared.launch(link, from: .widget)
        #endif
        return .result()
    }
}
