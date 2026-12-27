import AppIntents
import SwiftUI

enum Palette {
    static let ground = Color(red: 0.055, green: 0.07, blue: 0.10)
    static let surface = Color(red: 0.13, green: 0.16, blue: 0.21)
    static let raised = Color(red: 0.19, green: 0.23, blue: 0.29)
    static let accent = Color(red: 0.36, green: 0.80, blue: 0.70)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.38)
}

/// Botón del widget: ocupa toda su celda para que sea fácil acertarle.
struct WidgetKey: View {
    let key: RemoteKey
    var body: some View {
        Button(intent: PressKeyIntent(key)) {
            Image(systemName: key.symbol)
                .font(.system(size: key == .center ? 12 : 17, weight: .semibold))
                .foregroundStyle(key == .power ? Palette.danger : key == .center ? Palette.accent : .white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(key.label)
    }
}

struct WidgetGrid: View {
    let rows: [[RemoteKey]]
    var body: some View {
        VStack(spacing: 6) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(row, id: \.self) { WidgetKey(key: $0) }
                }
            }
        }
    }
}

enum WidgetSize { case small, medium, large }

struct RemoteWidgetView: View {
    let size: WidgetSize
    private let pad: [[RemoteKey]] = [[.back, .up, .home], [.left, .center, .right], [.rewind, .down, .fastForward]]
    private let side: [[RemoteKey]] = [[.power, .volumeUp], [.playPause, .volumeDown], [.settings, .mute]]

    var body: some View {
        switch size {
        case .small: WidgetGrid(rows: side)
        case .medium:
            HStack(spacing: 14) {
                WidgetGrid(rows: pad)
                WidgetGrid(rows: side).frame(maxWidth: 116)
            }
        case .large:
            VStack(spacing: 14) {
                WidgetGrid(rows: [[.power, .settings, .input]]).frame(height: 46)
                WidgetGrid(rows: pad)
                WidgetGrid(rows: [[.volumeDown, .mute, .volumeUp, .playPause]]).frame(height: 46)
                HStack(spacing: 6) {
                    ForEach(TVApp.all) { app in
                        Button(intent: LaunchAppIntent(app)) {
                            Text(app.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(height: 40)
            }
        }
    }
}
