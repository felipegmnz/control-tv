import SwiftUI

@main
struct ControlTVApp: App {
    @StateObject private var controller = TVController.shared
    @Environment(\.scenePhase) private var phase

    init() {
        #if DEBUG
        if CommandLine.arguments.contains("-demo") { TVController.shared.showDemo() }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(controller)
                .preferredColorScheme(.dark)
                .tint(Palette.accent)
        }
        .onChange(of: phase) { _, new in
            #if DEBUG
            if CommandLine.arguments.contains("-demo") || NSClassFromString("XCTestCase") != nil { return }
            #endif
            if new == .active { Task { await controller.connect() } }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var controller: TVController
    var body: some View {
        ZStack {
            Palette.ground.ignoresSafeArea()
            if controller.tv == nil { SetupView() } else { RemoteView() }
        }
    }
}
