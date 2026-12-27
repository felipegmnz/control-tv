import SwiftUI

/// Primera vez: buscar la tele en el Wi-Fi y emparejarla.
struct SetupView: View {
    @StateObject private var discovery = Discovery()
    @State private var target: SavedTV?
    @State private var busy: String?
    @State private var error: String?
    @State private var showManual = false
    @State private var address = ""
    @State private var showDiagnostics = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Elegí tu tele").font(.largeTitle.bold())
                    Text("Tiene que estar encendida y en el mismo Wi-Fi que este iPhone.")
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 32)

                VStack(spacing: 10) {
                    ForEach(discovery.names, id: \.self) { name in
                        Button { pick(name) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "tv").font(.title3).foregroundStyle(Palette.accent)
                                Text(name).font(.headline).foregroundStyle(.white)
                                Spacer()
                                if busy == name { ProgressView() } else {
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }
                            }
                            .padding(18)
                            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .disabled(busy != nil)
                    }
                    if discovery.names.isEmpty {
                        HStack(spacing: 14) {
                            ProgressView()
                            Text("Buscando teles…").foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(18)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }

                if discovery.denied {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Falta el permiso de red local. Activalo en Ajustes para que la app pueda ver la tele.")
                        Button("Abrir Ajustes") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .fontWeight(.semibold)
                    }
                }
                if let error { Text(error).foregroundStyle(Palette.danger) }

                DisclosureGroup("¿No aparece? Escribí su IP", isExpanded: $showManual) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("En la tele: Ajustes, Red e Internet, y tu Wi-Fi.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        HStack {
                            TextField("192.168.0.10", text: $address)
                                .keyboardType(.decimalPad)
                                .padding(14)
                                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            Button("Seguir") {
                                let host = address.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
                                target = SavedTV(name: "Mi tele", host: host)
                            }
                            .fontWeight(.semibold)
                            .disabled(address.isEmpty)
                        }
                    }
                    .padding(.top, 12)
                }

                // Acá todavía no hay menú, y es donde suelen fallar la búsqueda y el emparejamiento.
                Button("Ver diagnóstico", systemImage: "waveform.path.ecg") { showDiagnostics = true }
                    .fontWeight(.semibold)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .onAppear { discovery.start() }
        .onDisappear { discovery.stop() }
        .sheet(item: $target) { PairingView(tv: $0) }
        .sheet(isPresented: $showDiagnostics) { DiagnosticsView() }
    }

    private func pick(_ name: String) {
        busy = name
        error = nil
        Task {
            defer { busy = nil }
            do {
                target = SavedTV(name: name, host: try await Discovery.resolve(name), serviceName: name)
            } catch {
                self.error = "Encontré \(name), pero no respondió. Probá de nuevo."
            }
        }
    }
}

extension SavedTV: Identifiable { var id: String { host + name } }

struct PairingView: View {
    let tv: SavedTV
    @EnvironmentObject private var controller: TVController
    @Environment(\.dismiss) private var dismiss
    @State private var session: PairingSession?
    @State private var codeShown = false
    @State private var working = false
    @State private var code = ""
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(codeShown ? "Escribí el código" : "Conectando con \(tv.name)").font(.title.bold())
            if codeShown {
                Text("Son los 6 caracteres que aparecen en la tele: números y letras de la A a la F.")
                    .foregroundStyle(.secondary)
                TextField("A1B2C3", text: $code)
                    .font(.system(size: 34, weight: .semibold, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .focused($focused)
                    .padding(.vertical, 16)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .onChange(of: code) { _, new in
                        let clean = String(new.uppercased().filter(\.isHexDigit).prefix(6))
                        if clean != new { code = clean } else if clean.count == 6 { finish() }
                    }
            }
            if working { ProgressView().frame(maxWidth: .infinity) }
            if let error {
                Text(error).foregroundStyle(Palette.danger)
                Button("Pedir otro código") { start() }.fontWeight(.semibold)
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.ground.ignoresSafeArea())
        .presentationDetents([.large])
        .onAppear { start() }
        .onDisappear { session?.cancel() }
    }

    private func start() {
        session?.cancel()
        code = ""
        error = nil
        codeShown = false
        working = true
        Task {
            defer { working = false }
            do {
                let new = try PairingSession(tv: tv)
                session = new
                try await new.start()
                codeShown = true
                focused = true
            } catch { self.error = error.localizedDescription }
        }
    }

    private func finish() {
        guard let session, !working else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await session.finish(code: code)
                controller.save(tv)
                dismiss()
                await controller.connect()
            } catch {
                self.error = error.localizedDescription
                code = ""
                focused = true
            }
        }
    }
}
