import SwiftUI
import AppKit
import ProDockCore

@MainActor
final class AddPoolFormState: ObservableObject {
    @Published var name: String = ""
    @Published var kind: StoragePoolKind = .directExternal
    @Published var hostVolumeUUID: String = ""
    @Published var hostPartitionUUID: String = ""
    @Published var backingImageRel: String = ""
    @Published var targetVolumeUUID: String = ""
    @Published var mountPoint: String = ""
    @Published var autoMount: Bool = true
    @Published var ejectPhysical: Bool = true
    @Published var disableSpotlight: Bool = true
    @Published var minFreePercent: Int = 10
    @Published var message: String?
}

struct AddPoolSheetView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var form = AddPoolFormState()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Tambah / Scan Storage Pool Eksternal")
                    .font(.headline)
                Spacer()
                Button("Scan SSD") {
                    viewModel.scanExternalDrives()
                }
                .buttonStyle(.bordered)
                Button("Tutup") {
                    viewModel.showAddPoolSheet = false
                }
                .buttonStyle(.borderless)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if viewModel.driveCandidates.isEmpty {
                        Text("Tidak ada SSD eksternal lain yang terdeteksi saat ini. Colok drive lalu klik Scan SSD, atau isi UUID secara manual.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .cornerRadius(8)
                    } else {
                        ForEach(viewModel.driveCandidates) { cand in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(cand.name) (\(cand.filesystem))")
                                        .font(.subheadline.weight(.semibold))
                                    Text("Mount: \(cand.mountPoint) · UUID: \(cand.volumeUUID)")
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    if !cand.detectedBackingImages.isEmpty {
                                        Text("Backing Image ditemukan: \(cand.detectedBackingImages.joined(separator: ", "))")
                                            .font(.caption2)
                                            .foregroundStyle(.blue)
                                    }
                                }
                                Spacer()
                                Button("Isi Otomatis") {
                                    fill(from: cand)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            .padding(10)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .cornerRadius(8)
                        }
                    }

                    Divider()

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text("Nama Storage Pool")
                            TextField("Mis. SSD Kerja Cadangan", text: $form.name)
                                .textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("Tipe")
                            Picker("", selection: $form.kind) {
                                Text(StoragePoolKind.directExternal.displayName).tag(StoragePoolKind.directExternal)
                                Text(StoragePoolKind.backingImage.displayName).tag(StoragePoolKind.backingImage)
                            }
                            .labelsHidden()
                        }
                        GridRow {
                            Text("Host Volume UUID")
                            TextField("UUID Volume Fisik", text: $form.hostVolumeUUID)
                                .textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("Host Partition UUID")
                            TextField("(Opsional)", text: $form.hostPartitionUUID)
                                .textFieldStyle(.roundedBorder)
                        }
                        if form.kind == .backingImage {
                            GridRow {
                                Text("Path Backing Image")
                                TextField("Mis. DevSSD.sparsebundle", text: $form.backingImageRel)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }
                        GridRow {
                            Text("Target Volume UUID")
                            TextField("UUID Volume Target", text: $form.targetVolumeUUID)
                                .textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("Mount Point")
                            TextField("/Volumes/NamaVolume", text: $form.mountPoint)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    .font(.caption)

                    HStack(spacing: 16) {
                        Toggle("Auto-mount saat dicolok", isOn: $form.autoMount)
                        Toggle("Eject fisik saat Safe Eject", isOn: $form.ejectPhysical)
                        Toggle("Matikan Spotlight", isOn: $form.disableSpotlight)
                    }
                    .font(.caption)

                    if let msg = form.message {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.blue)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Simpan Storage Pool") {
                    save()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 580, height: 500)
        .onAppear {
            viewModel.scanExternalDrives()
        }
    }

    private func fill(from cand: PhysicalDriveCandidate) {
        form.name = cand.name
        form.hostVolumeUUID = cand.volumeUUID
        form.hostPartitionUUID = cand.partitionUUID ?? ""
        if let firstImg = cand.detectedBackingImages.first {
            form.kind = .backingImage
            form.backingImageRel = firstImg
            let base = URL(fileURLWithPath: firstImg).deletingPathExtension().lastPathComponent
            form.mountPoint = "/Volumes/\(base)"
            form.targetVolumeUUID = ""
            form.message = "Backing Image '\(firstImg)' terdeteksi. Isi Target Volume UUID dari diskutil info bila sudah ter-mount."
        } else {
            form.kind = .directExternal
            form.backingImageRel = ""
            form.targetVolumeUUID = cand.volumeUUID
            form.mountPoint = cand.mountPoint
            form.message = "Data drive '\(cand.name)' terisi otomatis."
        }
    }

    private func save() {
        let name = form.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let hostUUID = form.hostVolumeUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetUUID = form.targetVolumeUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        let mp = form.mountPoint.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !name.isEmpty, !hostUUID.isEmpty, !mp.isEmpty else {
            form.message = "Nama, Host Volume UUID, dan Mount Point wajib diisi."
            return
        }

        let pool = StoragePool(
            name: name,
            kind: form.kind,
            hostVolumeUUID: hostUUID,
            hostPartitionUUID: form.hostPartitionUUID.isEmpty ? nil : form.hostPartitionUUID,
            backingImageRelativePath: form.kind == .backingImage ? form.backingImageRel : nil,
            targetVolumeUUID: targetUUID.isEmpty ? hostUUID : targetUUID,
            mountPoint: mp,
            projectsSubpath: "Code",
            ejectPhysicalOnEject: form.ejectPhysical,
            autoMount: form.autoMount,
            minFreeSpacePercent: form.minFreePercent,
            disableSpotlight: form.disableSpotlight,
            legacyDevSSDAdaptor: false,
            enabled: true
        )
        viewModel.upsertPool(pool)
        viewModel.showAddPoolSheet = false
    }
}

@MainActor
final class SettingsFormState: ObservableObject {
    @Published var workspaceRoot: String
    @Published var staleDays: Int
    @Published var projectionMode: ProjectionMode

    init(workspaceRoot: String, staleDays: Int, projectionMode: ProjectionMode) {
        self.workspaceRoot = workspaceRoot
        self.staleDays = staleDays
        self.projectionMode = projectionMode
    }
}

struct SettingsSheetView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var form: SettingsFormState

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self.form = SettingsFormState(
            workspaceRoot: viewModel.config.workspaceRoot,
            staleDays: viewModel.config.staleThresholdDays,
            projectionMode: viewModel.config.projectionMode
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Pengaturan ProDock")
                    .font(.headline)
                Spacer()
                Button("Tutup") {
                    viewModel.showSettingsSheet = false
                }
                .buttonStyle(.borderless)
            }

            GroupBox("Workspace Root & Stale Project") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Workspace Root:")
                            .frame(width: 140, alignment: .leading)
                        TextField("~/Code", text: $form.workspaceRoot)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                    }

                    HStack {
                        Text("Ambang Stale Project:")
                            .frame(width: 140, alignment: .leading)
                        Stepper("\(form.staleDays) hari tidak tersentuh", value: $form.staleDays, in: 7...365)
                    }

                    HStack {
                        Text("Mode Penemuan Repo:")
                            .frame(width: 140, alignment: .leading)
                        Picker("", selection: $form.projectionMode) {
                            ForEach(ProjectionMode.allCases, id: \.self) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .labelsHidden()
                    }
                }
                .padding(8)
            }

            GroupBox("Otomatisasi & Keamanan") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Jalankan ProDock otomatis saat Login", isOn: Binding(
                        get: { viewModel.loginLaunchEnabled },
                        set: { viewModel.setLoginLaunch(enabled: $0) }
                    ))
                    HStack {
                        Text("Adaptor ~/.devssd (LaunchAgent com.user.mount-devssd):")
                            .font(.caption)
                        Spacer()
                        Text(viewModel.isLegacyAgentLoaded ? "TERPASANG" : "TIDAK ADA")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(viewModel.isLegacyAgentLoaded ? .green : .secondary)
                    }
                }
                .padding(8)
            }

            HStack {
                Spacer()
                Button("Simpan Pengaturan") {
                    viewModel.updateWorkspaceSettings(
                        workspaceRoot: form.workspaceRoot,
                        staleThresholdDays: form.staleDays,
                        projectionMode: form.projectionMode
                    )
                    viewModel.showSettingsSheet = false
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 560, height: 390)
    }
}

struct OnboardingSheetView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.title2)
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pre-Flight Check ProDock")
                        .font(.headline)
                    Text("git dan gh (GitHub CLI) adalah dependensi wajib untuk tracer repositori & Milestone.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            dependencyRow(status: viewModel.preflight.git)
            dependencyRow(status: viewModel.preflight.gh)

            Spacer()

            HStack {
                Button("Cek Ulang") {
                    viewModel.rerunPreflight()
                }
                .buttonStyle(.bordered)
                Spacer()
                Button(viewModel.preflight.isAllReady ? "Mulai Gunakan ProDock" : "Lanjutkan Sementara") {
                    viewModel.showOnboardingSheet = false
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 520, height: 320)
    }

    private func dependencyRow(status: DependencyCheckStatus) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: status.isReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(status.isReady ? .green : .orange)
                Text(status.toolName)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(status.isReady ? "SIAP" : "PERLU TINDAKAN")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(status.isReady ? .green : .orange)
            }
            if let ver = status.version {
                Text(ver + (status.accountName.map { " · login: @\($0)" } ?? ""))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if !status.remediationHint.isEmpty {
                Text(status.remediationHint)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(8)
    }
}
