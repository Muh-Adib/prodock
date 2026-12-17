import SwiftUI
import ProDockCore

struct MenuBarPopoverView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            healthHeader
            Divider()

            if !viewModel.preflight.isAllReady {
                preflightBanner
            }

            if let banner = viewModel.banner {
                feedbackBanner(banner)
            }

            if let pendingSleep = viewModel.sleepGuardStates.values.first(where: \.needsUserAction) {
                HStack(spacing: 8) {
                    Image(systemName: "moon.zzz.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(pendingSleep.phase.badgeText)
                            .font(.caption.weight(.bold))
                        Text(pendingSleep.poolName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Pulihkan") {
                        viewModel.completeSleepRecovery(poolID: pendingSleep.poolID, terminateStaleHolders: !pendingSleep.stalePIDs.isEmpty)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                }
                .padding(10)
                .background(Color.orange.opacity(0.12))
            }

            ScrollView {
                VStack(spacing: 12) {
                    summaryTilesRow

                    if viewModel.externalSnapshots.isEmpty {
                        internalOnlyBox
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("External Storage Pools")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(viewModel.externalSnapshots) { snap in
                                PopoverExternalRow(snapshot: snap, viewModel: viewModel)
                            }
                        }
                    }
                }
                .padding(14)
            }
            .frame(maxHeight: 430)

            Divider()
            footerBar
        }
        .frame(width: 404)
        .background(AtmosphericBackground(accent: ModuleAccent.drivesGuard.color))
    }

    private var healthHeader: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(statusColor.opacity(0.16))
                    .frame(width: 34, height: 34)
                Image(systemName: statusIcon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(statusColor)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("ProDock")
                    .font(.headline)
                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            let anyExternalMounted = viewModel.externalSnapshots.contains { $0.targetMounted || $0.hostConnected }
            if anyExternalMounted {
                Button("Eject Semua") {
                    viewModel.safeEjectAllExternal()
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
                .controlSize(.small)
            }

            Button {
                viewModel.onOpenMainWindow?(.cacheArtifacts)
            } label: {
                Image(systemName: "shippingbox")
                    .font(.system(size: 13))
            }
            .buttonStyle(.borderless)
            .help("Buka Cache & Build Artifacts")

            Button {
                viewModel.onOpenMainWindow?(.contextRoadmap)
            } label: {
                Image(systemName: "tray")
                    .font(.system(size: 13))
            }
            .buttonStyle(.borderless)
            .help("Buka Context & Roadmap Handoff")

            Button {
                viewModel.onOpenMainWindow?(.drivesGuard)
            } label: {
                Image(systemName: "macwindow")
                    .font(.system(size: 13))
            }
            .buttonStyle(.borderless)
            .help("Buka Jendela Utama ProDock")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var summaryTilesRow: some View {
        HStack(spacing: 10) {
            if let internalSnap = viewModel.internalSnapshot, let sp = internalSnap.targetSpace {
                let internalRepos = viewModel.repoIndex.projects.filter { !$0.isExternal }.count
                let sub: String = {
                    if let pressure = viewModel.systemPressure, pressure.swapStarvationRisk {
                        return "Swap \(DiskSpaceInfo.formatBytes(pressure.swapUsedBytes)) · Risiko penuh"
                    }
                    if internalSnap.isLowSpace && internalRepos > 0 {
                        return "\(internalRepos) repo internal · Klik offload"
                    }
                    return "Bebas dari \(DiskSpaceInfo.formatBytes(sp.totalBytes))"
                }()
                Button {
                    viewModel.onOpenMainWindow?(.drivesGuard)
                } label: {
                    MetricTile(
                        title: "Internal Mac",
                        value: DiskSpaceInfo.formatBytes(sp.freeBytes),
                        subtitle: sub,
                        systemImage: "internaldrive",
                        tint: internalSnap.isLowSpace ? .red : ModuleAccent.drivesGuard.color
                    )
                }
                .buttonStyle(.plain)
            } else {
                MetricTile(
                    title: "Internal Mac",
                    value: "-",
                    subtitle: "Memuat kapasitas...",
                    systemImage: "internaldrive",
                    tint: ModuleAccent.drivesGuard.color
                )
            }

            Button {
                viewModel.onOpenMainWindow?(.reposProjections)
            } label: {
                MetricTile(
                    title: "Repo Index",
                    value: "\(viewModel.repoIndex.projects.count) Project",
                    subtitle: "\(viewModel.staleProjectsCount) stale · \(viewModel.projectionIssuesCount) perlu sync",
                    systemImage: "folder.badge.gearshape",
                    tint: viewModel.conflictCount > 0 ? .red : ModuleAccent.reposProjections.color
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var statusColor: Color {
        if viewModel.externalSnapshots.contains(where: { $0.phase == .collisionOrError || $0.phase == .needsVerification }) {
            return .red
        }
        if viewModel.externalSnapshots.contains(where: { $0.phase == .readyBusy }) {
            return .orange
        }
        if viewModel.externalSnapshots.contains(where: { $0.phase == .readyIdle }) {
            return ModuleAccent.healthLogs.color
        }
        return ModuleAccent.drivesGuard.color
    }

    private var statusIcon: String {
        if viewModel.externalSnapshots.contains(where: { $0.phase == .collisionOrError || $0.phase == .needsVerification }) {
            return "exclamationmark.shield.fill"
        }
        if viewModel.externalSnapshots.contains(where: { $0.phase == .readyBusy }) {
            return "person.2.wave.2.fill"
        }
        return "checkmark.shield.fill"
    }

    private var headerSubtitle: String {
        let extCount = viewModel.externalSnapshots.count
        let readyCount = viewModel.externalSnapshots.filter(\.targetMounted).count
        if extCount == 0 {
            return "Mode Internal-Only · Siap"
        }
        return "\(readyCount)/\(extCount) Storage Pool eksternal aktif"
    }

    private var preflightBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("Pre-Flight: git / gh perlu dicek.")
                .font(.caption)
            Spacer()
            Button("Periksa") {
                viewModel.onOpenMainWindow?(.healthLogs)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
    }

    private func feedbackBanner(_ banner: BannerFeedback) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(banner.isError ? .red : .green)
            Text(banner.message)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button {
                viewModel.banner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(banner.isError ? Color.red.opacity(0.12) : Color.green.opacity(0.12))
    }

    private var internalOnlyBox: some View {
        VStack(spacing: 8) {
            Text("Tidak Ada SSD Eksternal Terdaftar")
                .font(.subheadline.weight(.semibold))
            Text("Anda tetap dapat mengelola Repo Index internal, atau colok SSD lalu buka ProDock untuk menambah Storage Pool.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Buka ProDock & Scan SSD") {
                viewModel.showAddPoolSheet = true
                viewModel.onOpenMainWindow?(.drivesGuard)
            }
            .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.drivesGuard.color))
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    private var footerBar: some View {
        HStack {
            Button {
                viewModel.onOpenMainWindow?(.drivesGuard)
            } label: {
                Label("Buka ProDock", systemImage: "macwindow")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)

            Spacer()

            Button("Scan Repo") {
                viewModel.scanRepoIndex()
            }
            .buttonStyle(.borderless)
            .font(.caption)

            Text("·")
                .foregroundStyle(.secondary)

            Button("Keluar") {
                viewModel.onQuit?()
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

struct PopoverExternalRow: View {
    let snapshot: StoragePoolSnapshot
    @ObservedObject var viewModel: AppViewModel

    private var isBusy: Bool {
        viewModel.busyPoolIDs.contains(snapshot.id)
            || snapshot.phase == .mounting
            || snapshot.phase == .ejecting
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(snapshot.pool.name)
                        .font(.subheadline.weight(.semibold))
                    Text(snapshot.pool.mountPoint)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusBadge(phase: snapshot.phase)
            }

            if let space = snapshot.targetSpace ?? snapshot.hostSpace {
                let ratio = space.totalBytes > 0 ? Double(space.usedBytes) / Double(space.totalBytes) : 0
                ProgressView(value: min(max(ratio, 0), 1))
                    .tint(snapshot.isLowSpace ? .red : ModuleAccent.drivesGuard.color)
                    .controlSize(.small)
                HStack {
                    Text("Bebas \(DiskSpaceInfo.formatBytes(space.freeBytes))")
                        .monospacedDigit()
                    Spacer()
                    Text("dari \(DiskSpaceInfo.formatBytes(space.totalBytes))")
                        .monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            if !snapshot.activeHolders.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(snapshot.activeHolders.prefix(3)) { holder in
                        HStack(spacing: 6) {
                            Image(systemName: holder.category == .agentOrCoding ? "terminal.fill" : "gearshape.2")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                            Text("\(holder.command) (PID \(holder.pid))")
                                .font(.caption2.weight(.medium))
                                .monospacedDigit()
                            if let proj = holder.inferredProject {
                                Text(proj)
                                    .font(.caption2)
                                    .foregroundStyle(.blue)
                            }
                            Spacer()
                            if holder.isSafeToTerminate {
                                Button("SIGTERM") {
                                    viewModel.terminateSingleHolder(pool: snapshot.pool, pid: holder.pid)
                                }
                                .font(.caption2)
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.orange.opacity(0.1))
                )
            }

            if isBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Memproses — jangan cabut kabel SSD")
                        .font(.caption)
                        .foregroundStyle(.blue)
                }
            } else if snapshot.targetMounted {
                if snapshot.activeHolders.isEmpty && snapshot.writerLocks.filter(\.isAlive).isEmpty {
                    Button {
                        viewModel.safeEject(pool: snapshot.pool)
                    } label: {
                        Label("Safe Eject", systemImage: "eject.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.healthLogs.color))
                } else {
                    let terminable = snapshot.allTerminableHolders
                    if !terminable.isEmpty {
                        Button {
                            viewModel.terminateHoldersAndEject(pool: snapshot.pool, pids: terminable.map(\.pid))
                        } label: {
                            Label("Hentikan Agen (\(terminable.count)) & Safe Eject", systemImage: "stop.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(CapsuleActionButtonStyle(tint: .orange))
                    }
                }
            } else if snapshot.hostConnected {
                Button {
                    viewModel.safeMount(pool: snapshot.pool)
                } label: {
                    Label("Mount Aman", systemImage: "externaldrive.badge.checkmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.drivesGuard.color))
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

struct StatusBadge: View {
    let phase: PoolStatusPhase

    var body: some View {
        StatusPill(text: phase.badgeText, color: color)
    }

    private var color: Color {
        switch phase {
        case .readyIdle: return ModuleAccent.healthLogs.color
        case .readyBusy: return .orange
        case .mounting, .ejecting: return ModuleAccent.drivesGuard.color
        case .ejectedSafeToUnplug, .disconnected: return .secondary
        case .maintenanceFreeze: return .yellow
        case .collisionOrError, .needsVerification: return .red
        }
    }
}
