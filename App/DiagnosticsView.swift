import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// Lo que pasó entre el iPhone y la tele, de lo más nuevo a lo más viejo.
struct DiagnosticsView: View {
    @ObservedObject private var log = DiagnosticLog.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let entries = log.entries
        NavigationStack {
            List(entries.reversed()) { entry in
                DiagnosticRow(entry: entry)
                    .listRowBackground(Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Palette.ground.ignoresSafeArea())
            .overlay {
                if entries.isEmpty {
                    ContentUnavailableView("Todavía no hay eventos", systemImage: "waveform.path.ecg",
                                           description: Text("Usá la app o el widget y van a aparecer acá."))
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { footer(isEmpty: entries.isEmpty) }
            .navigationTitle("Diagnóstico")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
        }
    }

    private func footer(isEmpty: Bool) -> some View {
        VStack(spacing: 10) {
            ShareLink(item: DiagnosticReport(), preview: SharePreview("Diagnóstico de Control TV")) {
                Label("Compartir registro", systemImage: "square.and.arrow.up")
                    .font(.headline)
                    .foregroundStyle(Palette.ground)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 14).padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .background(Palette.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .disabled(isEmpty)
            .opacity(isEmpty ? 0.4 : 1)
            Text("No incluye códigos, claves ni lo que escribís.")
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Palette.ground.ignoresSafeArea())
    }
}

private struct DiagnosticRow: View {
    let entry: DiagnosticLog.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Con letra muy grande no entra en un renglón y pasa a dos.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    tags
                    Spacer(minLength: 8)
                    time
                }
                VStack(alignment: .leading, spacing: 4) {
                    tags
                    time
                }
            }
            Text(entry.text)
                .font(.subheadline)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var tags: some View {
        HStack(spacing: 8) {
            Text(entry.category.rawValue)
                .font(.caption.bold())
                .foregroundStyle(Palette.accent)
            if entry.origin == .widget {
                Text("Widget")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Palette.raised, in: Capsule())
            }
        }
    }

    private var time: some View {
        Text(entry.date, format: .dateTime.day().month(.abbreviated).hour().minute().second())
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
    }
}

/// El archivo se arma recién al compartir, con el registro de ese momento.
private struct DiagnosticReport: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { _ in
            SentTransferredFile(try DiagnosticLog.shared.export())
        }
    }
}
