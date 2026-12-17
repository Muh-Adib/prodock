import SwiftUI
import ProDockCore

struct DrivesGuardView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerStage

                if !viewModel.preflight.isAllReady {
                    preflightAlertCard
                }

                if let banner = viewModel.banner {
                    inlineBanner(banner)
                }

                let pendingSleepRecoveries = viewModel.sleepGuardStates.values.filter(\.needsUserAction)
                ForEach(pendingSleepRecoveries) { sgState in
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "moon.zzz.fill")
                            .font(.title2)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("Sleep Guard — \(sgState.poolName)")
                                    .font(.headline)
                                StatusPill(text: sgState.phase.badgeText, color: .orange)
                            }
                            Text(sgState.detailMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            viewModel.completeSleepRecovery(poolID: sgState.poolID, terminateStaleHolders: !sgState.stalePIDs.isEmpty)
                        } label: {
                            Label("Pulihkan 1-Klik", systemImage: "arrow.uturn.backward.circle.fill")
                        }
                        .buttonStyle(CapsuleActionButtonStyle(tint: .orange))
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: ConcentricRadius.outer).fill(Color.orange.opacity(0.10)))
                    .overlay(RoundedRectangle(cornerRadius: ConcentricRadius.outer).stroke(Color.orange.opacity(0.32), lineWidth: 1))
                }

                topSummaryTiles

                if let pressure = viewModel.systemPressure {
                    memoryPressureCard(pressure)
                }

                if let drill = viewModel.lastSleepDrillReport {
                    sleepDrillBanner(drill)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Daftar Storage Pools")
                        .font(.headline)

                    ForEach(viewModel.snapshots) { snapshot in
                        WorkspacePoolRow(snapshot: snapshot, viewModel: viewModel)
                    }
                }
            }
            .padding(24)
        }
        .background(AtmosphericBackground(accent: ModuleAccent.drivesGuard.color))
        .sheet(isPresented: $viewModel.showInternalOffloadSheet) {
            InternalOffloadSheetView(viewModel: viewModel)
        }
    }

    private var headerStage: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Drives & Guard")
                    .font(.title2.weight(.bold))
                Text("Pemantauan Storage Pool internal & eksternal, Active Holders, serta Safe Eject tanpa -force.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()

            let anyExternalMounted = viewModel.externalSnapshots.contains { $0.targetMounted || $0.hostConnected }
            if anyExternalMounted {
                Button {
                    viewModel.runSleepGuardDrill()
                } label: {
                    Label("Uji Sleep Guard", systemImage: "moon.zzz")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())

                Button {
                    viewModel.safeEjectAllExternal()
                } label: {
                    Label("Eject Semua SSD", systemImage: "eject.fill")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }

            Button {
                viewModel.showAddPoolSheet = true
            } label: {
                Label("Tambah / Scan SSD", systemImage: "plus")
            }
            .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.drivesGuard.color))
        }
    }

    private var topSummaryTiles: some View {
        HStack(spacing: 12) {
            let internalFree = viewModel.internalSnapshot?.targetSpace.map { DiskSpaceInfo.formatBytes($0.freeBytes) } ?? "-"
            let internalTotal = viewModel.internalSnapshot?.targetSpace.map { DiskSpaceInfo.formatBytes($0.totalBytes) } ?? "-"
            MetricTile(
                title: "Ruang Internal",
                value: internalFree,
                subtitle: "Tersedia dari \(internalTotal)",
                systemImage: "internaldrive",
                tint: (viewModel.internalSnapshot?.isLowSpace ?? false) ? .red : ModuleAccent.drivesGuard.color
            )

            let extReady = viewModel.externalSnapshots.filter(\.targetMounted).count
            MetricTile(
                title: "Storage Pool Eksternal",
                value: "\(extReady) / \(viewModel.externalSnapshots.count)",
                subtitle: extReady > 0 ? "Ter-mount & terverifikasi UUID" : "Mode Internal-Only aktif",
                systemImage: "externaldrive.connected.to.line.below",
                tint: extReady > 0 ? ModuleAccent.healthLogs.color : .secondary
            )

            let activeHolders = viewModel.externalSnapshots.reduce(0) { $0 + $1.activeHolders.count }
            MetricTile(
                title: "Active Holders",
                value: "\(activeHolders)",
                subtitle: activeHolders == 0 ? "Nol pemegang — siap Safe Eject" : "Menahan pelepasan SSD",
                systemImage: "terminal",
                tint: activeHolders > 0 ? .orange : ModuleAccent.healthLogs.color
            )
        }
    }

    private var preflightAlertCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(.title3)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Dependensi Wajib (`git` / `gh`) Perlu Perhatian")
                    .font(.subheadline.weight(.semibold))
                Text("ProDock memakai git & GitHub CLI (gh) sebagai tracer repositori standar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Buka Pre-Flight") {
                viewModel.showOnboardingSheet = true
            }
            .buttonStyle(SecondaryCapsuleButtonStyle())
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.orange.opacity(0.12))
        )
    }

    private func inlineBanner(_ banner: BannerFeedback) -> some View {
        HStack(spacing: 10) {
            Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(banner.isError ? .red : ModuleAccent.healthLogs.color)
            Text(banner.message)
                .font(.callout)
            Spacer()
            Button {
                viewModel.banner = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(banner.isError ? Color.red.opacity(0.12) : ModuleAccent.healthLogs.color.opacity(0.12))
        )
    }

    private func sleepDrillBanner(_ drill: SleepGuardDrillReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: drill.withinBudget ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(drill.withinBudget ? ModuleAccent.healthLogs.color : .orange)
                Text(drill.summaryMessage)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    viewModel.lastSleepDrillReport = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
            }
            ForEach(drill.pools) { p in
                Text("• \(p.poolName): \(p.notes)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: ConcentricRadius.outer)
                .fill((drill.withinBudget ? ModuleAccent.healthLogs.color : Color.orange).opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ConcentricRadius.outer)
                .stroke((drill.withinBudget ? ModuleAccent.healthLogs.color : Color.orange).opacity(0.28), lineWidth: 1)
        )
    }

    private func memoryPressureCard(_ pressure: SystemPressureSnapshot) -> some View {
        let tintColor: Color = {
            if pressure.swapStarvationRisk || pressure.memoryPressureLevel == .critical { return .red }
            if pressure.memoryPressureLevel == .elevated { return .orange }
            return ModuleAccent.healthLogs.color
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: pressure.swapStarvationRisk ? "exclamationmark.triangle.fill" : "memorychip")
                    .foregroundStyle(tintColor)
                Text("Memory & Swap Pressure Guard")
                    .font(.subheadline.weight(.semibold))
                StatusPill(
                    text: pressure.swapStarvationRisk ? "RISIKO SWAP STARVATION" : pressure.memoryPressureLevel.badgeText,
                    color: tintColor
                )
                Spacer()
                Text("RAM \(DiskSpaceInfo.formatBytes(pressure.physicalMemoryBytes)) · Terkompresi \(DiskSpaceInfo.formatBytes(pressure.compressedBytes)) · Swap \(DiskSpaceInfo.formatBytes(pressure.swapUsedBytes)) / \(DiskSpaceInfo.formatBytes(pressure.swapTotalBytes))")
                    .font(.system(.caption2, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Text(pressure.advisoryMessage)
                .font(.caption)
                .foregroundStyle(pressure.swapStarvationRisk ? tintColor : .secondary)

            if !pressure.topMemoryApps.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(pressure.topMemoryApps.prefix(5)) { app in
                            HStack(spacing: 6) {
                                Text(app.appName)
                                    .font(.caption2.weight(.semibold))
                                Text("\(DiskSpaceInfo.formatBytes(app.totalRSSBytes)) (\(app.processCount)p)")
                                    .font(.system(.caption2, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor).opacity(0.8)))
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: ConcentricRadius.outer).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(
            RoundedRectangle(cornerRadius: ConcentricRadius.outer)
                .stroke(pressure.swapStarvationRisk ? tintColor.opacity(0.38) : Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

struct WorkspacePoolRow: View {
    let snapshot: StoragePoolSnapshot
    @ObservedObject var viewModel: AppViewModel

    private var isBusy: Bool {
        viewModel.busyPoolIDs.contains(snapshot.id)
            || snapshot.phase == .mounting
            || snapshot.phase == .ejecting
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill((snapshot.pool.kind == .internalPool ? ModuleAccent.drivesGuard.color : .secondary).opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: snapshot.pool.kind == .internalPool ? "internaldrive.fill" : "externaldrive.fill")
                        .font(.title3)
                        .foregroundStyle(snapshot.pool.kind == .internalPool ? ModuleAccent.drivesGuard.color : .primary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(snapshot.pool.name)
                            .font(.headline)
                        StatusPill(text: snapshot.pool.kind.shortLabel, color: .secondary)
                        if snapshot.pool.legacyDevSSDAdaptor {
                            StatusPill(text: "ADAPTOR DEVSSD", color: ModuleAccent.drivesGuard.color)
                        }
                    }

                    Text("Mount: \(snapshot.pool.mountPoint)  ·  UUID: \(snapshot.pool.targetVolumeUUID)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)

                    Text(snapshot.statusMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }

                Spacer()
                StatusBadge(phase: snapshot.phase)
            }

            if snapshot.needsVerification {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text("Terdeteksi Unplanned Detach sebelum ini. Jalankan Verifikasi sebelum melanjutkan kerja.")
                        .font(.caption)
                    Spacer()
                    Button("Verifikasi Sekarang") {
                        viewModel.runHealthCheck(pool: snapshot.pool)
                    }
                    .buttonStyle(SecondaryCapsuleButtonStyle())
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.1)))
            }

            if snapshot.hostConnected || snapshot.targetMounted {
                HStack(spacing: 18) {
                    if let targetSpace = snapshot.targetSpace {
                        spaceBlock(
                            title: snapshot.pool.kind == .backingImage ? "Volume APFS" : "Kapasitas Volume",
                            space: targetSpace,
                            minPct: snapshot.pool.minFreeSpacePercent
                        )
                    }
                    if snapshot.pool.kind == .backingImage, let hostSpace = snapshot.hostSpace {
                        spaceBlock(
                            title: "Physical Drive (Host)",
                            space: hostSpace,
                            minPct: snapshot.pool.minFreeSpacePercent
                        )
                    }
                }
            }

            if !snapshot.writerLocks.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Writer Locks (\(snapshot.writerLocks.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(snapshot.writerLocks) { lock in
                        HStack {
                            Image(systemName: lock.isAlive ? "lock.fill" : "lock.slash")
                                .foregroundStyle(lock.isAlive ? .orange : .secondary)
                            Text("\(lock.name) — PID \(lock.pid.map(String.init) ?? "-") (\(lock.owner))")
                                .font(.system(.caption, design: .monospaced))
                            Spacer()
                            StatusPill(text: lock.isAlive ? "AKTIF" : "STALE", color: lock.isAlive ? .orange : .secondary)
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
            }

            if !snapshot.activeHolders.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Active Holders (\(snapshot.activeHolders.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    ForEach(snapshot.activeHolders) { holder in
                        HStack(spacing: 8) {
                            Image(systemName: holder.category == .agentOrCoding ? "terminal.fill" : "gearshape.2")
                                .foregroundStyle(holder.category == .agentOrCoding ? .orange : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(holder.command)
                                        .font(.caption.weight(.semibold))
                                    Text("PID \(holder.pid)")
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    if let proj = holder.inferredProject {
                                        StatusPill(text: proj, color: ModuleAccent.reposProjections.color)
                                    }
                                }
                                Text(holder.samplePath)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            if holder.isSafeToTerminate {
                                Button("Hentikan (SIGTERM)") {
                                    viewModel.terminateSingleHolder(pool: snapshot.pool, pid: holder.pid)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            } else {
                                Text("Dilindungi")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
            }

            if snapshot.pool.kind == .internalPool,
               let relief = viewModel.internalReliefReport,
               (relief.isLowSpace || !relief.internalRepoCandidates.isEmpty) {
                internalReliefSection(relief)
            }

            Divider()

                HStack(spacing: 10) {
                if isBusy {
                    ProgressView().controlSize(.small)
                    Text("Operasi sedang berlangsung — jangan cabut kabel SSD")
                        .font(.caption)
                        .foregroundStyle(.blue)
                } else if snapshot.pool.kind == .internalPool {
                    Button {
                        viewModel.openInFinder(snapshot: snapshot)
                    } label: {
                        Label("Buka Workspace Root", systemImage: "folder")
                    }
                    .buttonStyle(SecondaryCapsuleButtonStyle())

                    IconActionButton(systemImage: "stethoscope", tooltip: "Verifikasi Internal Storage Pool") {
                        viewModel.runHealthCheck(pool: snapshot.pool)
                    }

                    IconActionButton(systemImage: "arrow.clockwise", tooltip: "Analisis Ulang Ruang Disk Internal") {
                        viewModel.refreshInternalDiskAdvisor()
                    }
                } else {
                    if snapshot.targetMounted {
                        if snapshot.activeHolders.isEmpty && snapshot.writerLocks.filter(\.isAlive).isEmpty {
                            Button {
                                viewModel.safeEject(pool: snapshot.pool, imageOnly: false)
                            } label: {
                                Label("Safe Eject", systemImage: "eject.fill")
                            }
                            .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.healthLogs.color))
                        } else {
                            let terminable = snapshot.allTerminableHolders
                            if !terminable.isEmpty {
                                Button {
                                    viewModel.terminateHoldersAndEject(pool: snapshot.pool, pids: terminable.map(\.pid))
                                } label: {
                                    Label("Hentikan Proses (\(terminable.count)) & Safe Eject", systemImage: "stop.circle.fill")
                                }
                                .buttonStyle(CapsuleActionButtonStyle(tint: .orange))
                            }
                        }
                    } else if snapshot.hostConnected {
                        Button {
                            viewModel.safeMount(pool: snapshot.pool)
                        } label: {
                            Label("Mount Aman", systemImage: "externaldrive.badge.checkmark")
                        }
                        .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.drivesGuard.color))
                    }

                    Spacer()

                    if snapshot.targetMounted || snapshot.hostConnected {
                        IconActionButton(systemImage: "folder", tooltip: "Buka di Finder") {
                            viewModel.openInFinder(snapshot: snapshot)
                        }
                    }

                    IconActionButton(systemImage: "stethoscope", tooltip: "Verifikasi Kesehatan Volume") {
                        viewModel.runHealthCheck(pool: snapshot.pool)
                    }

                    let isFrozen = snapshot.maintenanceMode != nil
                    IconActionButton(
                        systemImage: "snowflake",
                        activeImage: "lock.open",
                        isActive: isFrozen,
                        tint: .orange,
                        tooltip: isFrozen ? "Buka Maintenance Freeze" : "Aktifkan Maintenance Freeze"
                    ) {
                        viewModel.toggleMaintenanceFreeze(pool: snapshot.pool, enable: !isFrozen)
                    }

                    if snapshot.pool.kind == .backingImage && snapshot.targetMounted && snapshot.activeHolders.isEmpty {
                        IconActionButton(
                            systemImage: "eject",
                            tooltip: "Eject Backing Image saja (untuk pemadatan)"
                        ) {
                            viewModel.safeEject(pool: snapshot.pool, imageOnly: true)
                        }
                    }

                    if !snapshot.pool.legacyDevSSDAdaptor {
                        IconActionButton(
                            systemImage: "trash",
                            tooltip: "Hapus Storage Pool dari daftar",
                            isDestructive: true
                        ) {
                            viewModel.deletePool(id: snapshot.pool.id)
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func internalReliefSection(_ relief: InternalDiskReliefReport) -> some View {
        let tintColor: Color = relief.isLowSpace ? .orange : ModuleAccent.drivesGuard.color
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: relief.isLowSpace ? "externaldrive.badge.exclamationmark" : "arrow.right.doc.on.clipboard")
                    .foregroundStyle(tintColor)
                Text("Solusi Ruang Disk Internal")
                    .font(.caption.weight(.semibold))
                StatusPill(
                    text: "\(relief.internalRepoCandidates.count) REPO INTERNAL (\(DiskSpaceInfo.formatBytes(relief.totalOffloadableRepoBytes)))",
                    color: tintColor
                )
                Spacer()
                if relief.recommendedTargetPoolName != nil {
                    Text("Estimasi bebas: \(DiskSpaceInfo.formatBytes(relief.internalFreeBytes)) -> \(DiskSpaceInfo.formatBytes(relief.projectedFreeBytesAfterRepoOffload))")
                        .font(.system(.caption2, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(ModuleAccent.healthLogs.color)
                }
            }

            HStack(spacing: 10) {
                reliefPillMetric(label: "Repo Internal", bytes: relief.totalOffloadableRepoBytes)
                reliefPillMetric(label: "Build Cache", bytes: relief.internalArtifactBytes)
                reliefPillMetric(label: "Pkg Store", bytes: relief.internalPackageStoreBytes)
                reliefPillMetric(label: "Dev Cache", bytes: relief.totalRegeneratableCacheBytes)
                reliefPillMetric(label: "Agent Sessions", bytes: relief.internalAgentSessionBytes)
            }

            HStack(spacing: 8) {
                if !relief.internalRepoCandidates.isEmpty {
                    Button {
                        viewModel.openInternalOffloadSheet()
                    } label: {
                        Label("Pindahkan Repo Internal ke SSD...", systemImage: "arrow.up.right.square.fill")
                    }
                    .buttonStyle(CapsuleActionButtonStyle(tint: relief.isLowSpace ? .orange : ModuleAccent.drivesGuard.color))
                }

                if relief.totalRegeneratableCacheBytes > 0 {
                    Button("Bersihkan Dev Cache (\(DiskSpaceInfo.formatBytes(relief.totalRegeneratableCacheBytes)))") {
                        viewModel.cleanRegeneratableDevCaches()
                    }
                    .buttonStyle(SecondaryCapsuleButtonStyle())
                }

                Button("Bersihkan Cache...") {
                    viewModel.selectedSection = .cacheArtifacts
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())

                Button("Arsip Sesi...") {
                    viewModel.selectedSection = .contextRoadmap
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())

                Spacer()
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: ConcentricRadius.inner).fill(tintColor.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: ConcentricRadius.inner).stroke(tintColor.opacity(0.24), lineWidth: 1))
    }

    private func reliefPillMetric(label: String, bytes: Int64) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(DiskSpaceInfo.formatBytes(bytes))
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
    }

    private func spaceBlock(title: String, space: DiskSpaceInfo, minPct: Int) -> some View {
        let ratio = space.totalBytes > 0 ? Double(space.usedBytes) / Double(space.totalBytes) : 0
        let low = space.freePercent < Double(minPct)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                Spacer()
                Text("Bebas \(DiskSpaceInfo.formatBytes(space.freeBytes)) / \(DiskSpaceInfo.formatBytes(space.totalBytes))")
                    .font(.system(.caption2, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(low ? .red : .secondary)
            }
            ProgressView(value: min(max(ratio, 0), 1))
                .tint(low ? .red : ModuleAccent.drivesGuard.color)
        }
        .frame(maxWidth: .infinity)
    }
}

@MainActor
final class InternalOffloadFormState: ObservableObject {
    @Published var targetPoolID: UUID?

    init(initialPoolID: UUID?) {
        self.targetPoolID = initialPoolID
    }
}

struct InternalOffloadSheetView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var form: InternalOffloadFormState

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        let initial = viewModel.internalReliefReport?.recommendedTargetPoolID
            ?? viewModel.externalSnapshots.first(where: \.targetMounted)?.pool.id
        self.form = InternalOffloadFormState(initialPoolID: initial)
    }

    var body: some View {
        let report = viewModel.internalReliefReport
        let candidates = report?.internalRepoCandidates ?? []
        let targetPools = viewModel.externalSnapshots.filter(\.targetMounted)
        let selectedBytes = candidates
            .filter { viewModel.selectedOffloadProjectIDs.contains($0.id) }
            .reduce(Int64(0)) { $0 + $1.totalBytes }
        let projectedFree = (report?.internalFreeBytes ?? 0) + selectedBytes

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "externaldrive.badge.plus")
                    .font(.title2)
                    .foregroundStyle(ModuleAccent.drivesGuard.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pindahkan Repo Internal ke SSD Eksternal")
                        .font(.headline)
                    Text("ProDock memakai rsync + verifikasi git HEAD + atomic swap, lalu menjaga symlink di Workspace Root.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if candidates.isEmpty {
                Text("Tidak ada repo yang berada di disk internal.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                List(candidates) { cand in
                    HStack(alignment: .center, spacing: 10) {
                        Toggle("", isOn: Binding(
                            get: { viewModel.selectedOffloadProjectIDs.contains(cand.id) },
                            set: { on in
                                if on && cand.isReadyToOffload {
                                    viewModel.selectedOffloadProjectIDs.insert(cand.id)
                                } else {
                                    viewModel.selectedOffloadProjectIDs.remove(cand.id)
                                }
                            }
                        ))
                        .labelsHidden()
                        .disabled(!cand.isReadyToOffload)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(cand.project.name)
                                    .font(.caption.weight(.semibold))
                                Text(cand.project.branch)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                if let block = cand.blockReason {
                                    StatusPill(text: "TERBLOKIR", color: .orange)
                                        .help(block)
                                }
                            }
                            Text(cand.blockReason ?? cand.recommendedAction)
                                .font(.caption2)
                                .foregroundStyle(cand.blockReason != nil ? .orange : .secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            if !cand.isReadyToOffload && cand.buildArtifactBytes > 0 {
                                Button("Bersihkan Artifact") {
                                    viewModel.cleanInternalBuildArtifacts(for: cand.project)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                            if cand.activeHolderCount > 0 {
                                Button("SIGTERM (\(cand.activeHolderCount))") {
                                    viewModel.terminateInternalRepoHolders(for: cand.project)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(DiskSpaceInfo.formatBytes(cand.totalBytes))
                                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                                    .monospacedDigit()
                                if cand.buildArtifactBytes > 0 {
                                    Text("Artifact \(DiskSpaceInfo.formatBytes(cand.buildArtifactBytes))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 220)
                .cornerRadius(ConcentricRadius.inner)
            }

            if targetPools.isEmpty {
                Text("Belum ada SSD eksternal yang ter-mount sebagai tujuan.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                Picker("Storage Pool Tujuan:", selection: Binding(
                    get: { form.targetPoolID ?? targetPools.first?.pool.id ?? UUID() },
                    set: { form.targetPoolID = $0 }
                )) {
                    ForEach(targetPools) { snap in
                        let freeStr = snap.targetSpace.map { " — bebas \(DiskSpaceInfo.formatBytes($0.freeBytes))" } ?? ""
                        Text("\(snap.pool.name) (\(snap.pool.mountPoint))\(freeStr)").tag(snap.pool.id)
                    }
                }
            }

            Toggle("Lewati build cache (.next, dist, .turbo, target) saat menyalin (lebih cepat & hemat ruang)", isOn: $viewModel.offloadExcludeBuildArtifacts)
                .font(.caption)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Terpilih: \(viewModel.selectedOffloadProjectIDs.count) repo (\(DiskSpaceInfo.formatBytes(selectedBytes)))")
                        .font(.caption.weight(.semibold))
                    if let report {
                        Text("Ruang bebas internal: \(DiskSpaceInfo.formatBytes(report.internalFreeBytes)) -> ~\(DiskSpaceInfo.formatBytes(projectedFree))")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(ModuleAccent.healthLogs.color)
                    }
                }
                Spacer()
                Button("Batal") {
                    viewModel.showInternalOffloadSheet = false
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())

                Button {
                    let chosenID = form.targetPoolID ?? targetPools.first?.pool.id
                    if let pool = targetPools.first(where: { $0.pool.id == chosenID })?.pool {
                        viewModel.offloadSelectedInternalRepos(
                            toPool: pool,
                            excludeBuildArtifacts: viewModel.offloadExcludeBuildArtifacts
                        )
                    }
                } label: {
                    if viewModel.isOffloadingRepos {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Pindahkan Aman ke SSD", systemImage: "arrow.up.right.square.fill")
                    }
                }
                .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.drivesGuard.color))
                .disabled(viewModel.selectedOffloadProjectIDs.isEmpty || targetPools.isEmpty || viewModel.isOffloadingRepos)
            }
        }
        .padding(20)
        .frame(width: 590)
    }
}
