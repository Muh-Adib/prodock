import SwiftUI
import ProDockCore

struct CacheArtifactsView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                headerStage

                if let banner = viewModel.banner {
                    HStack(spacing: 10) {
                        Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(banner.isError ? .red : ModuleAccent.healthLogs.color)
                        Text(banner.message)
                            .font(.callout)
                        Spacer()
                        IconActionButton(systemImage: "xmark", tooltip: "Tutup pesan") {
                            viewModel.banner = nil
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: ConcentricRadius.popoverOuter)
                            .fill(banner.isError ? Color.red.opacity(0.12) : ModuleAccent.healthLogs.color.opacity(0.12))
                    )
                }

                metricsRow
                subTabBar
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)

            Divider()

            subTabContent
        }
        .background(AtmosphericBackground(accent: ModuleAccent.cacheArtifacts.color))
        .sheet(isPresented: $viewModel.showCleanPreviewSheet) {
            CleanPreviewSheetView(viewModel: viewModel)
        }
    }

    private var headerStage: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Cache & Artifacts")
                    .font(.title2.weight(.bold))
                Text("Package Store per-volume APFS (bun, pnpm, npm), Build Artifact basi, dan umur fisik SSD.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                viewModel.scanCacheAndArtifacts()
            } label: {
                if viewModel.isScanningCache {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Memindai...")
                    }
                } else {
                    Label("Scan Cache & Artefak", systemImage: "magnifyingglass")
                }
            }
            .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.cacheArtifacts.color))
            .disabled(viewModel.isScanningCache)
        }
    }

    private var metricsRow: some View {
        HStack(spacing: 12) {
            MetricTile(
                title: "Build Artifacts",
                value: DiskSpaceInfo.formatBytes(viewModel.cacheSnapshot.totalArtifactBytes),
                subtitle: "\(viewModel.cacheSnapshot.artifacts.count) folder · Stale \(DiskSpaceInfo.formatBytes(viewModel.cacheSnapshot.staleArtifactBytes))",
                systemImage: "shippingbox",
                tint: ModuleAccent.cacheArtifacts.color
            )

            MetricTile(
                title: "Package Stores",
                value: DiskSpaceInfo.formatBytes(viewModel.cacheSnapshot.totalStoreBytes),
                subtitle: "\(viewModel.cacheSnapshot.packageStores.filter(\.existsOnDisk).count) lokasi terdeteksi",
                systemImage: "square.stack.3d.up",
                tint: ModuleAccent.reposProjections.color
            )

            MetricTile(
                title: "Backing Image Slack",
                value: DiskSpaceInfo.formatBytes(viewModel.cacheSnapshot.totalSlackBytes),
                subtitle: "Ruang yang bisa dipadatkan (compact)",
                systemImage: "externaldrive.badge.timemachine",
                tint: ModuleAccent.drivesGuard.color
            )
        }
    }

    private var subTabBar: some View {
        HStack(spacing: 8) {
            ForEach(CacheSubTab.allCases) { tab in
                let selected = viewModel.cacheSubTab == tab
                Button {
                    viewModel.cacheSubTab = tab
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: selected ? tab.filledIcon : tab.outlineIcon)
                            .font(.caption.weight(.medium))
                        Text(tab.title)
                            .font(.caption.weight(selected ? .semibold : .regular))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(selected ? ModuleAccent.cacheArtifacts.color.opacity(0.18) : Color(nsColor: .controlBackgroundColor))
                    )
                    .foregroundStyle(selected ? ModuleAccent.cacheArtifacts.color : .primary)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var subTabContent: some View {
        switch viewModel.cacheSubTab {
        case .artifacts:
            artifactsPane
        case .stores:
            storesPane
        case .longevity:
            longevityPane
        }
    }

    // MARK: - Sub-Tab 1: Build Artifacts

    private var artifactsPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(ArtifactFilterMode.allCases) { mode in
                    let selected = viewModel.artifactFilter == mode
                    Button {
                        viewModel.artifactFilter = mode
                    } label: {
                        Text(mode.title)
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(selected ? ModuleAccent.cacheArtifacts.color.opacity(0.16) : Color(nsColor: .controlBackgroundColor))
                            )
                            .foregroundStyle(selected ? ModuleAccent.cacheArtifacts.color : .primary)
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button("Pilih Semua Stale") {
                    viewModel.selectAllStaleArtifacts()
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
                .controlSize(.small)

                if !viewModel.selectedArtifactIDs.isEmpty {
                    IconActionButton(systemImage: "xmark.circle", tooltip: "Kosongkan pilihan") {
                        viewModel.clearArtifactSelection()
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)

            if viewModel.filteredArtifacts.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "shippingbox")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("Belum ada Build Artifact di filter ini")
                        .font(.headline)
                    Text("Klik 'Scan Cache & Artefak' untuk mengukur node_modules, .next, dist, target, dan .build.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(viewModel.filteredArtifacts) { item in
                    let isSelected = viewModel.selectedArtifactIDs.contains(item.id)
                    HStack(spacing: 10) {
                        Button {
                            viewModel.toggleArtifactSelection(item.id)
                        } label: {
                            Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                                .font(.body)
                                .foregroundStyle(isSelected ? ModuleAccent.cacheArtifacts.color : .secondary)
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("\(item.projectName) / \(item.artifactName)")
                                    .font(.subheadline.weight(.semibold))
                                if item.isProjectStale {
                                    StatusPill(text: "STALE", color: .orange)
                                }
                                StatusPill(text: item.storagePoolName, color: .secondary)
                            }
                            Text(item.path)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer()

                        Text((item.measurementTimedOut && item.sizeBytes == 0) ? "Ukuran tertunda" : DiskSpaceInfo.formatBytes(item.sizeBytes))
                            .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                            .foregroundStyle((item.measurementTimedOut && item.sizeBytes == 0) ? .secondary : .primary)
                            .monospacedDigit()

                        IconActionButton(systemImage: "folder", tooltip: "Tampilkan di Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }

            Divider()

            HStack {
                Text("\(viewModel.selectedArtifactIDs.count) item dipilih · Total Reclaimable: \(DiskSpaceInfo.formatBytes(viewModel.selectedArtifactBytes))")
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                Spacer()
                Button {
                    viewModel.showCleanPreviewSheet = true
                } label: {
                    Label("Pratinjau & Bersihkan", systemImage: "trash")
                }
                .buttonStyle(CapsuleActionButtonStyle(tint: .red))
                .disabled(viewModel.selectedArtifactIDs.isEmpty || viewModel.isCleaningCache)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Sub-Tab 2: Package Stores

    private var storesPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Per-Volume Co-Located Package Store menjaga agar install bun/pnpm/npm memakai APFS copy-on-write di volume yang sama tanpa menggandakan data lintas kabel.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                let globalStores = viewModel.cacheSnapshot.packageStores.filter(\.isGlobalLegacyStore)
                if !globalStores.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Store Global Bawaan Sistem")
                            .font(.headline)
                        ForEach(globalStores) { st in
                            HStack(spacing: 12) {
                                Image(systemName: st.manager.iconName)
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(st.manager.displayName)
                                        .font(.subheadline.weight(.semibold))
                                    Text(st.storePath)
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(DiskSpaceInfo.formatBytes(st.sizeBytes))
                                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                    .monospacedDigit()
                                if st.existsOnDisk {
                                    if st.sizeBytes > 0 {
                                        Button("Bersihkan Cache") {
                                            viewModel.cleanGlobalLegacyStore(manager: st.manager)
                                        }
                                        .buttonStyle(SecondaryCapsuleButtonStyle())
                                        .controlSize(.small)
                                    }
                                    IconActionButton(systemImage: "folder", tooltip: "Buka di Finder") {
                                        NSWorkspace.shared.open(URL(fileURLWithPath: st.storePath))
                                    }
                                }
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: ConcentricRadius.outer).fill(Color(nsColor: .controlBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: ConcentricRadius.outer).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Co-Located Store per Storage Pool")
                        .font(.headline)

                    ForEach(viewModel.snapshots.filter(\.targetMounted)) { snap in
                        let poolStores = viewModel.cacheSnapshot.packageStores.filter { !$0.isGlobalLegacyStore && $0.poolID == snap.pool.id }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(snap.pool.name)
                                    .font(.subheadline.weight(.semibold))
                                StatusPill(text: snap.pool.kind.shortLabel, color: .secondary)
                                Spacer()
                            }

                            ForEach(PackageManagerKind.allCases, id: \.self) { mgr in
                                let st = poolStores.first(where: { $0.manager == mgr })
                                let active = st?.isCoLocatedConfigured ?? false
                                HStack(spacing: 10) {
                                    Image(systemName: mgr.iconName)
                                        .foregroundStyle(active ? ModuleAccent.healthLogs.color : .secondary)
                                        .frame(width: 20)
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 6) {
                                            Text(mgr.displayName)
                                                .font(.caption.weight(.semibold))
                                            StatusPill(
                                                text: active ? "CO-LOCATED AKTIF" : "BELUM AKTIF",
                                                color: active ? ModuleAccent.healthLogs.color : .secondary
                                            )
                                        }
                                        Text(st?.storePath ?? viewModel.pkgStoreManager.coLocatedStorePath(for: snap.pool, manager: mgr))
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if let bytes = st?.sizeBytes, bytes > 0 {
                                        Text(DiskSpaceInfo.formatBytes(bytes))
                                            .font(.system(.caption, design: .monospaced))
                                            .monospacedDigit()
                                    }
                                    if active {
                                        Button("Kembalikan") {
                                            viewModel.revertCoLocatedStore(pool: snap.pool, manager: mgr)
                                        }
                                        .buttonStyle(SecondaryCapsuleButtonStyle())
                                        .controlSize(.small)
                                    } else {
                                        Button("Aktifkan") {
                                            viewModel.applyCoLocatedStore(pool: snap.pool, manager: mgr)
                                        }
                                        .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.reposProjections.color))
                                        .controlSize(.small)
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: ConcentricRadius.outer).fill(Color(nsColor: .controlBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: ConcentricRadius.outer).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    }
                }
            }
            .padding(24)
        }
    }

    // MARK: - Sub-Tab 3: Umur SSD

    private var longevityPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Perawatan Fisik SSD & Pemadatan Backing Image")
                    .font(.headline)

                if viewModel.cacheSnapshot.backingImageSlack.isEmpty {
                    Text("Tidak ada Storage Pool bertipe Backing Image (.sparsebundle) yang terhubung saat ini.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: ConcentricRadius.outer).fill(Color(nsColor: .controlBackgroundColor)))
                } else {
                    ForEach(viewModel.cacheSnapshot.backingImageSlack) { slack in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(slack.poolName)
                                    .font(.headline)
                                Spacer()
                                StatusPill(
                                    text: slack.spotlightDisabled ? "SPOTLIGHT NONAKTIF" : "SPOTLIGHT AKTIF",
                                    color: slack.spotlightDisabled ? ModuleAccent.healthLogs.color : .orange
                                )
                            }

                            Text(slack.imagePath)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)

                            HStack(spacing: 16) {
                                VStack(alignment: .leading) {
                                    Text("Ukuran Fisik Sparsebundle")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text(DiskSpaceInfo.formatBytes(slack.physicalSizeBytes))
                                        .font(.subheadline.weight(.semibold))
                                        .monospacedDigit()
                                }
                                VStack(alignment: .leading) {
                                    Text("Terpakai Virtual APFS")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text(DiskSpaceInfo.formatBytes(slack.virtualUsedBytes))
                                        .font(.subheadline.weight(.semibold))
                                        .monospacedDigit()
                                }
                                VStack(alignment: .leading) {
                                    Text("Estimasi Slack")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text(DiskSpaceInfo.formatBytes(slack.reclaimableSlackBytes))
                                        .font(.subheadline.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(ModuleAccent.cacheArtifacts.color)
                                }
                            }

                            HStack(spacing: 10) {
                                if let pool = viewModel.config.storagePools.first(where: { $0.id == slack.poolID }) {
                                    if !slack.spotlightDisabled {
                                        Button("Matikan Spotlight") {
                                            viewModel.disableSpotlight(pool: pool)
                                        }
                                        .buttonStyle(SecondaryCapsuleButtonStyle())
                                    }

                                    if slack.isDetachedAndCompactable {
                                        Button {
                                            viewModel.compactBackingImage(pool: pool)
                                        } label: {
                                            Label("Padatkan Image (hdiutil compact)", systemImage: "arrow.down.right.and.arrow.up.left")
                                        }
                                        .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.cacheArtifacts.color))
                                    } else {
                                        Text("Lepas volume via 'Eject Image Saja' di Drives & Guard sebelum memadatkan.")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .padding(16)
                        .background(RoundedRectangle(cornerRadius: ConcentricRadius.outer).fill(Color(nsColor: .controlBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: ConcentricRadius.outer).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    }
                }
            }
            .padding(24)
        }
    }
}

struct CleanPreviewSheetView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "trash.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pratinjau Pembersihan Build Artifact")
                        .font(.headline)
                    Text("Hanya folder artefak yang dipilih di bawah ini yang akan dihapus. Kode sumber dan .git tidak pernah disentuh.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            List(viewModel.selectedArtifacts) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(item.projectName) / \(item.artifactName)")
                            .font(.caption.weight(.semibold))
                        Text(item.path)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(DiskSpaceInfo.formatBytes(item.sizeBytes))
                        .font(.system(.caption, design: .monospaced))
                        .monospacedDigit()
                }
            }
            .frame(height: 220)
            .cornerRadius(ConcentricRadius.inner)

            HStack {
                Text("Total akan dibebaskan: \(DiskSpaceInfo.formatBytes(viewModel.selectedArtifactBytes))")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                Spacer()
                Button("Batal") {
                    viewModel.showCleanPreviewSheet = false
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
                Button("Hapus Permanen") {
                    viewModel.cleanSelectedArtifacts()
                }
                .buttonStyle(CapsuleActionButtonStyle(tint: .red))
            }
        }
        .padding(20)
        .frame(width: 560)
    }
}
