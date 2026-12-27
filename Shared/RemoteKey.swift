import Foundation

/// Teclas del control. `rawValue` es el código de tecla de Android.
enum RemoteKey: Int, CaseIterable {
    case home = 3, back = 4
    case up = 19, down = 20, left = 21, right = 22, center = 23
    case volumeUp = 24, volumeDown = 25, power = 26
    case enter = 66, delete = 67
    case playPause = 85, next = 87, previous = 88, rewind = 89, fastForward = 90
    case mute = 164, channelUp = 166, channelDown = 167, settings = 176, input = 178

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .back: "arrow.uturn.backward"
        case .up: "chevron.up"
        case .down: "chevron.down"
        case .left: "chevron.left"
        case .right: "chevron.right"
        case .center: "circle.fill"
        case .volumeUp: "speaker.plus.fill"
        case .volumeDown: "speaker.minus.fill"
        case .power: "power"
        case .enter: "return"
        case .delete: "delete.left"
        case .playPause: "playpause.fill"
        case .next: "forward.end.fill"
        case .previous: "backward.end.fill"
        case .rewind: "backward.fill"
        case .fastForward: "forward.fill"
        case .mute: "speaker.slash.fill"
        case .channelUp: "chevron.up.square"
        case .channelDown: "chevron.down.square"
        case .settings: "gearshape.fill"
        case .input: "rectangle.on.rectangle"
        }
    }

    var label: String {
        switch self {
        case .home: "Inicio"
        case .back: "Volver"
        case .up: "Arriba"
        case .down: "Abajo"
        case .left: "Izquierda"
        case .right: "Derecha"
        case .center: "Aceptar"
        case .volumeUp: "Subir volumen"
        case .volumeDown: "Bajar volumen"
        case .power: "Encender o apagar"
        case .enter: "Enter"
        case .delete: "Borrar"
        case .playPause: "Reproducir o pausar"
        case .next: "Siguiente"
        case .previous: "Anterior"
        case .rewind: "Retroceder"
        case .fastForward: "Adelantar"
        case .mute: "Silenciar"
        case .channelUp: "Canal siguiente"
        case .channelDown: "Canal anterior"
        case .settings: "Ajustes"
        case .input: "Entrada"
        }
    }
}

/// Apps de la tele que se abren con un toque.
struct TVApp: Identifiable {
    let name: String
    let link: String
    var id: String { name }

    static let all = [
        TVApp(name: "Netflix", link: "https://www.netflix.com/title"),
        TVApp(name: "YouTube", link: "https://www.youtube.com"),
        TVApp(name: "Prime", link: "https://app.primevideo.com"),
        TVApp(name: "Disney+", link: "https://www.disneyplus.com"),
    ]
}
