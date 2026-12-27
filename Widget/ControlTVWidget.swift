import AppIntents
import SwiftUI
import WidgetKit

struct RemoteEntry: TimelineEntry { let date: Date }

struct RemoteProvider: TimelineProvider {
    func placeholder(in context: Context) -> RemoteEntry { RemoteEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (RemoteEntry) -> Void) {
        completion(RemoteEntry(date: .now))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<RemoteEntry>) -> Void) {
        completion(Timeline(entries: [RemoteEntry(date: .now)], policy: .never))
    }
}

struct RemoteWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        RemoteWidgetView(size: family == .systemSmall ? .small : family == .systemLarge ? .large : .medium)
            .padding(12)
            .containerBackground(Palette.ground, for: .widget)
    }
}

struct RemoteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ControlTV", provider: RemoteProvider()) { _ in RemoteWidgetEntryView() }
            .configurationDisplayName("Control TV")
            .description("Manejá la tele desde la pantalla de inicio.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}

// Botones para el Centro de Control y la pantalla bloqueada (iOS 18 o posterior).
@available(iOS 18.0, *)
struct PowerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ControlTV.power") {
            ControlWidgetButton(action: PressKeyIntent(.power)) { Label("Tele", systemImage: "power") }
        }
        .displayName("Encender o apagar la tele")
    }
}

@available(iOS 18.0, *)
struct PlayPauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ControlTV.playpause") {
            ControlWidgetButton(action: PressKeyIntent(.playPause)) { Label("Pausa", systemImage: "playpause.fill") }
        }
        .displayName("Pausar la tele")
    }
}

@available(iOS 18.0, *)
struct MuteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ControlTV.mute") {
            ControlWidgetButton(action: PressKeyIntent(.mute)) { Label("Silenciar", systemImage: "speaker.slash.fill") }
        }
        .displayName("Silenciar la tele")
    }
}

@main
struct ControlTVWidgetBundle: WidgetBundle {
    var body: some Widget {
        RemoteWidget()
        if #available(iOS 18.0, *) {
            PowerControl()
            PlayPauseControl()
            MuteControl()
        }
    }
}
