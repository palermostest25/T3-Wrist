import DesignSystem
import SwiftUI
import T3Models
import UIKit
import WristCore

struct DiagnosticsView: View {
    @Environment(PhoneModel.self) private var model
    @State private var results: [UUID: [DiagnosticReport.Check]] = [:]
    @State private var isRunning = false

    var body: some View {
        List {
            ForEach(model.connections.connections) { connection in
                Section(connection.label) {
                    if let checks = results[connection.id] { ForEach(checks) { CheckRow(check: $0) } } else { ProgressView() }
                }
            }
            Section {
                Button("Run again") { Task { await run() } }.disabled(isRunning)
                ShareLink("Share report", item: report.text).disabled(isRunning || results.isEmpty)
            } footer: {
                Text("The report leaves out addresses, names, messages and access tokens.")
            }
        }
        .navigationTitle("Diagnostics")
        .task { await run() }
    }

    private var report: DiagnosticReport {
        DiagnosticReport(
            appVersion: PhoneModel.version, system: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
            sections: model.connections.connections.compactMap { connection in results[connection.id].map { (connection.label, $0) } })
    }

    private func run() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        results = [:]
        for connection in model.connections.connections { results[connection.id] = await model.diagnose(connection) }
    }
}

struct CheckRow: View {
    let check: DiagnosticReport.Check
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(check.name)
                Text(check.detail).font(.footnote).foregroundStyle(Color(Tokens.foregroundMuted))
            }
        } icon: {
            switch check.outcome {
            case .passed: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(Tokens.completed))
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(Color(Tokens.failed))
            case .skipped: Image(systemName: "minus.circle").foregroundStyle(Color(Tokens.foregroundMuted))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(check.outcome.rawValue)
    }
}
