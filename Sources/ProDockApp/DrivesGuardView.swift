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
                    .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.drivesGuard.color))

                    IconActionButton(systemImage: "stethoscope", tooltip: "Verifikasi Internal Storage Pool") {
                        viewModel.runHealthCheck(pool: snapshot.pool)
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
