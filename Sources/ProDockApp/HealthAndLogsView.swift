import SwiftUI
import AppKit
import ProDockCore

struct HealthAndLogsView: View {
    @ObservedObject var viewModel: AppViewModel

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SSD Health, I/O Budget & Debug Log")
                        .font(.title2.weight(.bold))
                    Text("Status dependensi wajib (git & gh), antrean serial anti-spike, hasil verifikasi volume, dan log JSONL terstruktur.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    NSWorkspace.shared.open(viewModel.logger.logsDirectory)
                } label: {
                    Label("Buka Folder Log", systemImage: "folder")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }

            HStack(alignment: .top, spacing: 12) {
                preflightBox
                ioBudgetBox
            }

            if let health = viewModel.lastHealthResult {
                healthResultBox(health)
            }

            Divider()

            logFilterBar
            logListTable
        }
        .padding(24)
        .background(AtmosphericBackground(accent: ModuleAccent.healthLogs.color))
        .onAppear {
            viewModel.refreshDebugLogs()
        }
    }

    private var preflightBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Pre-Flight Dependencies", systemImage: "terminal")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Cek Ulang") {
                    viewModel.rerunPreflight()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            HStack(spacing: 8) {
                Image(systemName: viewModel.preflight.git.isReady ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(viewModel.preflight.git.isReady ? ModuleAccent.healthLogs.color : .red)
                Text("git: \(viewModel.preflight.git.version ?? "tidak terpasang")")
                    .font(.system(.caption, design: .monospaced))
            }

            HStack(spacing: 8) {
                Image(systemName: viewModel.preflight.gh.isReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(viewModel.preflight.gh.isReady ? ModuleAccent.healthLogs.color : .orange)
                let acct = viewModel.preflight.gh.accountName.map { " (@\($0))" } ?? ""
                Text("gh: \(viewModel.preflight.gh.version ?? "tidak terpasang")\(acct)")
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
            }

            if !viewModel.preflight.isAllReady {
                Text(viewModel.preflight.gh.remediationHint.isEmpty ? viewModel.preflight.git.remediationHint : viewModel.preflight.gh.remediationHint)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private var ioBudgetBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Antrean I/O Budget (Serial)", systemImage: "gauge.with.dots.needle.33percent")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 8) {
                Circle()
                    .fill(viewModel.ioBudgetState.activeJobName != nil ? ModuleAccent.drivesGuard.color : ModuleAccent.healthLogs.color)
                    .frame(width: 8, height: 8)
                Text(viewModel.ioBudgetState.activeJobName ?? "Menganggur (tidak ada spike I/O)")
                    .font(.caption)
            }

            HStack(spacing: 16) {
                Text("Antrean: \(viewModel.ioBudgetState.pendingCount)")
                    .font(.system(.caption2, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text("Selesai sesi ini: \(viewModel.ioBudgetState.completedCount)")
                    .font(.system(.caption2, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Text("Operasi berat diserialisasi pada prioritas utility tanpa mengganggu sesi coding.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func healthResultBox(_ result: HealthCheckResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: result.success ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(result.success ? ModuleAccent.healthLogs.color : .orange)
                Text("Hasil Verifikasi \(viewModel.lastHealthPoolName): \(result.summary)")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Salin") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result.output, forType: .string)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            ScrollView {
                Text(result.output)
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 110)
            .padding(8)
            .background(Color(nsColor: .textBackgroundColor))
            .cornerRadius(8)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var logFilterBar: some View {
        HStack(spacing: 10) {
            Text("Debug Log (\(viewModel.debugLogs.count))")
                .font(.headline)
                .monospacedDigit()

            Spacer()

            Picker("Level", selection: Binding(
                get: { viewModel.logFilterLevel },
                set: { val in
                    viewModel.logFilterLevel = val
                    viewModel.refreshDebugLogs()
                }
            )) {
                Text("Semua Level").tag(Optional<LogLevel>.none)
                ForEach(LogLevel.allCases, id: \.self) { lvl in
                    Text(lvl.label).tag(Optional(lvl))
                }
            }
            .frame(width: 155)

            Picker("Kategori", selection: Binding(
                get: { viewModel.logFilterCategory },
                set: { val in
                    viewModel.logFilterCategory = val
                    viewModel.refreshDebugLogs()
                }
            )) {
                Text("Semua Kategori").tag(Optional<LogCategory>.none)
                ForEach(LogCategory.allCases, id: \.self) { cat in
                    Text(cat.displayName).tag(Optional(cat))
                }
            }
            .frame(width: 175)

            TextField("Cari action, pool, pesan...", text: Binding(
                get: { viewModel.logSearchText },
                set: { val in
                    viewModel.logSearchText = val
                    viewModel.refreshDebugLogs()
                }
            ))
            .textFieldStyle(.roundedBorder)
            .frame(width: 200)

            Button {
                viewModel.refreshDebugLogs()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .help("Muat ulang log")
        }
    }

    private var logListTable: some View {
        List(viewModel.debugLogs) { entry in
            HStack(alignment: .top, spacing: 8) {
                Text(Self.timeFormatter.string(from: entry.timestamp))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 60, alignment: .leading)

                StatusPill(text: entry.level.label, color: levelColor(entry.level))
                    .frame(width: 54, alignment: .leading)

                Text(entry.category.rawValue)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 78, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(entry.action)
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                        if let poolName = entry.poolName {
                            Text("[\(poolName)]")
                                .font(.caption2)
                                .foregroundStyle(.blue)
                        }
                        if let projName = entry.projectName {
                            Text(projName)
                                .font(.caption2)
                                .foregroundStyle(ModuleAccent.reposProjections.color)
                        }
                    }
                    Text(entry.message)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                }
            }
            .padding(.vertical, 2)
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cornerRadius(10)
    }

    private func levelColor(_ lvl: LogLevel) -> Color {
        switch lvl {
        case .debug: return .secondary
        case .info: return ModuleAccent.drivesGuard.color
        case .warn: return .orange
        case .error: return .red
        }
    }
}
