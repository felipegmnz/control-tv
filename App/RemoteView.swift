import SwiftUI

struct RemoteView: View {
    @EnvironmentObject private var controller: TVController
    @State private var feedback = 0
    @State private var showKeyboard = false
    @State private var pairing: SavedTV?
    @State private var showDiagnostics = false

    var body: some View {
        GeometryReader { geometry in
            let pad = min(geometry.size.width - 72, geometry.size.height * 0.40, 330)
            VStack(spacing: 0) {
                header
                if let message { banner(message).padding(.top, 10) }
                Spacer(minLength: 10)
                DPad(size: pad, press: press)
                Spacer(minLength: 10)
                VStack(spacing: 10) {
                    row([.back, .home, .settings])
                    row([.volumeDown, .mute, .volumeUp])
                    row([.rewind, .playPause, .fastForward])
                    apps
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: feedback)
        .sheet(isPresented: $showKeyboard) { KeyboardView(press: press) }
        .sheet(item: $pairing) { PairingView(tv: $0) }
        .sheet(isPresented: $showDiagnostics) { DiagnosticsView() }
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("-diagnostico") { showDiagnostics = true } }
        #endif
    }

    private var header: some View {
        HStack(spacing: 12) {
            Menu {
                Button("Reconectar", systemImage: "arrow.clockwise") { Task { await controller.connect() } }
                Button("Emparejar de nuevo", systemImage: "link") { pairing = controller.tv }
                Button("Diagnóstico", systemImage: "waveform.path.ecg") { showDiagnostics = true }
                Button("Cambiar de tele", systemImage: "tv", role: .destructive) { controller.forget() }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(controller.tv?.name ?? "").font(.headline).foregroundStyle(.white).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    Text(statusText).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            circle("keyboard", .white, "Teclado") { showKeyboard = true }
            circle("power", Palette.danger, RemoteKey.power.label) { press(.power) }
        }
        .padding(.top, 6)
    }

    private var statusText: String {
        switch controller.status {
        case .connected:
            if !controller.isOn { return "En reposo" }
            if let volume = controller.volume, volume.max > 0 {
                return volume.muted ? "En silencio" : "Volumen \(volume.level)"
            }
            return "Conectada"
        case .connecting: return "Conectando…"
        case .offline: return "Sin conexión"
        case .needsPairing: return "Sin emparejar"
        case .noTV: return ""
        }
    }

    private var message: (text: String, button: String, action: () -> Void)? {
        switch controller.status {
        case .offline(let why): (why, "Reintentar", { Task { await controller.connect() } })
        case .needsPairing: (TVError.notPaired.localizedDescription, "Emparejar", { pairing = controller.tv })
        default: nil
        }
    }

    private func banner(_ message: (text: String, button: String, action: () -> Void)) -> some View {
        HStack(spacing: 12) {
            Text(message.text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            Button(message.button, action: message.action).font(.subheadline.bold())
        }
        .padding(14)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var apps: some View {
        HStack(spacing: 8) {
            ForEach(TVApp.all) { app in
                Button {
                    feedback += 1
                    Task { try? await controller.launch(app.link) }
                } label: {
                    Text(app.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }

    private func row(_ keys: [RemoteKey]) -> some View {
        HStack(spacing: 10) {
            ForEach(keys, id: \.self) { key in
                Button { press(key) } label: {
                    Image(systemName: key.symbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonRepeatBehavior(key == .volumeUp || key == .volumeDown ? .enabled : .disabled)
                .accessibilityLabel(key.label)
            }
        }
    }

    private func circle(_ symbol: String, _ color: Color, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 48, height: 48)
                .background(Palette.surface, in: Circle())
        }
        .accessibilityLabel(label)
    }

    private func press(_ key: RemoteKey) {
        feedback += 1
        Task { try? await controller.press(key) }
    }
}

/// Cruceta. Mantener apretada una flecha la repite.
struct DPad: View {
    let size: CGFloat
    let press: (RemoteKey) -> Void

    var body: some View {
        ZStack {
            Circle().fill(Palette.surface)
            arrow(.up, x: 0, y: -1)
            arrow(.down, x: 0, y: 1)
            arrow(.left, x: -1, y: 0)
            arrow(.right, x: 1, y: 0)
            Button { press(.center) } label: {
                Text("OK")
                    .font(.title2.bold())
                    .foregroundStyle(Palette.ground)
                    .frame(width: size * 0.36, height: size * 0.36)
                    .background(Palette.accent, in: Circle())
            }
            .accessibilityLabel(RemoteKey.center.label)
        }
        .frame(width: size, height: size)
    }

    private func arrow(_ key: RemoteKey, x: CGFloat, y: CGFloat) -> some View {
        Button { press(key) } label: {
            Image(systemName: key.symbol)
                .font(.system(size: size * 0.09, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size * (x == 0 ? 0.46 : 0.30), height: size * (x == 0 ? 0.30 : 0.46))
                .contentShape(Rectangle())
        }
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(key.label)
        .offset(x: x * size * 0.34, y: y * size * 0.34)
    }
}

/// Escribir en la tele con el teclado del iPhone.
struct KeyboardView: View {
    let press: (RemoteKey) -> Void
    @EnvironmentObject private var controller: TVController
    @State private var text = ""
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Escribir en la tele").font(.title2.bold())
            Text("Primero elegí en la tele el campo donde querés escribir.")
                .font(.subheadline).foregroundStyle(.secondary)
            TextField("Buscar una película…", text: $text)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(16)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            HStack(spacing: 10) {
                Button("Borrar letra") { press(.delete) }.buttonStyle(.bordered)
                Button("Enter") { press(.enter) }.buttonStyle(.bordered)
                Spacer()
                Button("Enviar", action: send)
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Palette.ground)
                    .disabled(text.isEmpty)
            }
            if let error { Text(error).font(.subheadline).foregroundStyle(Palette.danger) }
            Spacer(minLength: 0)
        }
        .padding(24)
        .background(Palette.ground.ignoresSafeArea())
        .presentationDetents([.height(290), .large])
        .onAppear { focused = true }
    }

    private func send() {
        guard !text.isEmpty else { return }
        let sending = text
        Task {
            do {
                try await controller.write(sending)
                text = ""
                error = nil
            } catch { self.error = error.localizedDescription }
        }
    }
}
