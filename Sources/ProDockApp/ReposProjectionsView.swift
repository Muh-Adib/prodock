import SwiftUI
import ProDockCore

struct ReposProjectionsView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            headerStage
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 12)

            if let banner = viewModel.banner {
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
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(banner.isError ? Color.red.opacity(0.12) : ModuleAccent.healthLogs.color.opacity(0.12)))
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
            }

            filterStrip
                .padding(.horizontal, 24)
                .padding(.bottom, 12)

            Divider()

            HSplitView {
                leftPane
                    .frame(minWidth: 320, idealWidth: 420)

                rightInspector
                    .frame(minWidth: 300, idealWidth: 340, maxWidth: 420)
            }
        }
        .background(AtmosphericBackground(accent: ModuleAccent.reposProjections.color))
        .sheet(isPresented: $viewModel.showMoveProjectSheet) {
            if let project = viewModel.selectedProject {
                MoveProjectSheetView(project: project, viewModel: viewModel)
            }
        }
        .sheet(isPresented: $viewModel.showScratchTrashSheet) {
            ScratchTrashPreviewSheetView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showScratchInspectSheet) {
            if let detail = viewModel.inspectedScratchDetail {
                ScratchInspectDetailSheetView(detail: detail, viewModel: viewModel)
            }
        }
    }

    private var headerStage: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Repos & Projections")
                        .font(.title2.weight(.bold))
                    if viewModel.offlinePoolsPresent {
                        StatusPill(text: "MODE OFFLINE TERINDEKS", color: .secondary)
                    }
                }
                Text("Workspace Root: \(viewModel.config.workspaceRoot) · Ambang Stale: \(viewModel.config.staleThresholdDays) hari")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                viewModel.reconcileProjections(apply: true)
            } label: {
                Label("Auto-Heal Symlink", systemImage: "link.badge.plus")
            }
            .buttonStyle(SecondaryCapsuleButtonStyle())
            .disabled(viewModel.isScanningRepos)

            Button {
                viewModel.scanRepoIndex()
            } label: {
                if viewModel.isScanningRepos {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Memindai...")
                    }
                } else {
                    Label("Scan & Indeks", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.reposProjections.color))
            .disabled(viewModel.isScanningRepos)
        }
    }

    private var filterStrip: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(RepoFilterMode.allCases) { mode in
                        let isSelected = viewModel.repoFilter == mode
                        let count = countForFilter(mode)
                        Button {
                            viewModel.repoFilter = mode
                        } label: {
                            HStack(spacing: 5) {
                                Text(mode.title)
                                Text("\(count)")
                                    .monospacedDigit()
                                    .opacity(0.75)
                            }
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                Capsule()
                                    .fill(isSelected ? ModuleAccent.reposProjections.color.opacity(0.18) : Color(nsColor: .controlBackgroundColor))
                            )
                            .foregroundStyle(isSelected ? ModuleAccent.reposProjections.color : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 8)

            TextField("Cari project...", text: $viewModel.repoSearchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 150)
        }
    }

    private func countForFilter(_ mode: RepoFilterMode) -> Int {
        switch mode {
        case .all: return viewModel.repoIndex.projects.count
        case .external: return viewModel.repoIndex.projects.filter(\.isExternal).count
        case .internalOnly: return viewModel.repoIndex.projects.filter { !$0.isExternal }.count
        case .stale: return viewModel.staleProjectsCount
        case .conflicts: return viewModel.projectionIssuesCount
        case .groupsAndStray: return viewModel.repoIndex.projectGroups.count + viewModel.repoIndex.strayItems.count + viewModel.scratchSnapshot.items.count
        }
    }

    @ViewBuilder
    private var leftPane: some View {
        if viewModel.repoFilter == .groupsAndStray {
            groupsAndStrayList
        } else if viewModel.filteredProjects.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "folder.badge.questionmark")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("Tidak ada Project yang cocok")
                    .font(.headline)
                Text("Klik 'Scan & Indeks' untuk memindai seluruh Storage Pool atau ubah filter pencarian.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
        } else {
            List(viewModel.filteredProjects, selection: Binding(
                get: { viewModel.selectedProjectID },
                set: { viewModel.selectedProjectID = $0 }
            )) { project in
                ProjectListRow(
                    project: project,
                    defaultStaleDays: viewModel.config.staleThresholdDays
                )
                .tag(project.id)
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }

    private var groupsAndStrayList: some View {
        List {
            Section("Project Groups (\(viewModel.repoIndex.projectGroups.count))") {
                if viewModel.repoIndex.projectGroups.isEmpty {
                    Text("Tidak ada Project Group terdeteksi.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.repoIndex.projectGroups) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Image(systemName: "folder.fill.badge.person.crop")
                                    .foregroundStyle(ModuleAccent.reposProjections.color)
                                Text(group.name)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                StatusPill(text: group.storagePoolName, color: .secondary)
                            }
                            Text("Anggota Git Repo: \(group.memberProjectNames.joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(group.physicalPath)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            Section("Stray Items (\(viewModel.repoIndex.strayItems.count))") {
                if viewModel.repoIndex.strayItems.isEmpty {
                    Text("Workspace Root dan Storage Pool rapi — tidak ada Stray Item.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.repoIndex.strayItems) { stray in
                        HStack {
                            Image(systemName: stray.isDirectory ? "folder" : "doc")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(stray.name)
                                    .font(.caption.weight(.medium))
                                Text(stray.path)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if !stray.isDirectory {
                                Text(DiskSpaceInfo.formatBytes(stray.sizeBytes))
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            } else {
                                StatusPill(text: "NON-GIT DIR", color: .secondary)
                            }
                        }
                    }
                }
            }

            Section {
                if viewModel.scratchSnapshot.items.isEmpty {
                    HStack {
                        Text("Klik untuk memindai & menyortir folder scratch agen (~/.gemini/antigravity/scratch, ~/.troupe, dll).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Pindai Scratch") {
                            viewModel.scanAgentScratch()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Picker("Urutkan:", selection: $viewModel.scratchSort) {
                                ForEach(ScratchSortOption.allCases, id: \.self) { opt in
                                    Text(opt.displayName).tag(opt)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 175)

                            Picker("Filter:", selection: $viewModel.scratchFilter) {
                                ForEach(ScratchFilterOption.allCases, id: \.self) { f in
                                    Text(f.displayName).tag(f)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 145)

                            Spacer()

                            IconActionButton(
                                systemImage: "wand.and.stars",
                                tooltip: "Pilih otomatis item berstatus Kandidat Trash / Versi Lama"
                            ) {
                                viewModel.selectRecommendedTrashScratch()
                            }

                            if !viewModel.selectedScratchIDs.isEmpty {
                                Button("Trash (\(viewModel.selectedScratchIDs.count))") {
                                    viewModel.showScratchTrashSheet = true
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.orange)
                                .controlSize(.small)
                            }
                        }

                        ForEach(viewModel.displayedScratchItems) { scratch in
                            let isSelected = viewModel.selectedScratchIDs.contains(scratch.id)
                            HStack(spacing: 8) {
                                Button {
                                    viewModel.toggleScratchSelection(scratch.id)
                                } label: {
                                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(isSelected ? .orange : .secondary)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(scratch.name)
                                            .font(.caption.weight(.semibold))
                                        StatusPill(
                                            text: "\(scratch.recommendation.badgeText) \(scratch.confidenceScore)%",
                                            color: scratchBadgeColor(scratch.recommendation)
                                        )
                                        if scratch.isGitRepo {
                                            StatusPill(text: "GIT", color: ModuleAccent.healthLogs.color)
                                        }
                                    }
                                    Text(scratch.reasons.first ?? scratch.suggestedAction)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(DiskSpaceInfo.formatBytes(scratch.sizeBytes))
                                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                        .monospacedDigit()
                                    Text("\(scratch.ageDays)h · \(scratch.sourceLabel)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }

                                if scratch.isDirectory {
                                    IconActionButton(
                                        systemImage: "doc.text.magnifyingglass",
                                        tooltip: "Inspeksi isi & subfolder duplikat"
                                    ) {
                                        viewModel.inspectScratchItem(scratch)
                                    }
                                }

                                if scratch.recommendation == .adoptToPool {
                                    IconActionButton(
                                        systemImage: "externaldrive.badge.plus",
                                        tooltip: "Salin aman ke Storage Pool eksternal"
                                    ) {
                                        viewModel.adoptScratchItemToExternalPool(scratch)
                                    }
                                }

                                IconActionButton(systemImage: "folder", tooltip: "Tampilkan di Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: scratch.path)])
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Agent Scratch Triage (\(viewModel.scratchSnapshot.items.count) · Reclaimable \(DiskSpaceInfo.formatBytes(viewModel.scratchSnapshot.reclaimableTrashBytes)))")
                    Spacer()
                    Button(viewModel.isScanningScratch ? "Memindai..." : "Refresh") {
                        viewModel.scanAgentScratch()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(viewModel.isScanningScratch)
                }
            }
        }
        .listStyle(.inset)
    }

    @ViewBuilder
    private var rightInspector: some View {
        if let project = viewModel.selectedProject {
            ProjectInspectorPane(project: project, viewModel: viewModel)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "sidebar.right")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text("Pilih Project untuk melihat detail")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct ProjectListRow: View {
    let project: IndexedProject
    let defaultStaleDays: Int

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(project.name)
                        .font(.subheadline.weight(.semibold))
                    if let grp = project.projectGroupName {
                        StatusPill(text: grp, color: .secondary)
                    }
                    if project.worktrees.count > 1 {
                        StatusPill(text: "\(project.worktrees.count) WT", color: ModuleAccent.reposProjections.color)
                    }
                    if project.isStale(defaultThresholdDays: defaultStaleDays) {
                        let days = project.daysSinceTouched() ?? defaultStaleDays
                        StatusPill(text: "STALE \(days)H", color: .orange)
                    }
                }

                HStack(spacing: 8) {
                    Label(project.branch, systemImage: "arrow.triangle.branch")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                    if project.dirtyFileCount > 0 {
                        Text("\(project.dirtyFileCount) diubah")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .monospacedDigit()
                    }
                    if let trace = project.githubTrace, !trace.openPRs.isEmpty {
                        Text("\(trace.openPRs.count) PR")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(ModuleAccent.reposProjections.color)
                    }
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                StatusPill(text: project.projectionStatus.badgeText, color: projectionColor(project.projectionStatus))
                Text(project.storagePoolName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func projectionColor(_ status: ProjectionStatus) -> Color {
        switch status {
        case .internalNative: return ModuleAccent.drivesGuard.color
        case .synced: return ModuleAccent.healthLogs.color
        case .missing, .zeroByteFile, .wrongTarget: return .orange
        case .projectionConflict: return .red
        case .offline: return .secondary
        }
    }
}

struct ProjectInspectorPane: View {
    let project: IndexedProject
    @ObservedObject var viewModel: AppViewModel

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(project.name)
                            .font(.title3.weight(.bold))
                        Text(project.storagePoolName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusPill(
                        text: project.projectionStatus.badgeText,
                        color: project.projectionStatus == .projectionConflict ? .red : (project.projectionStatus.isHealthy ? ModuleAccent.healthLogs.color : .orange)
                    )
                }

                // Icon-based quick actions row
                HStack(spacing: 8) {
                    IconActionButton(systemImage: "folder", tooltip: "Buka di Finder") {
                        viewModel.openProjectInFinder(project: project)
                    }

                    IconActionButton(systemImage: "terminal", tooltip: "Buka di Terminal") {
                        viewModel.openProjectInTerminal(project: project)
                    }

                    IconActionButton(
                        systemImage: "arrow.triangle.branch",
                        isActive: project.githubTrace != nil,
                        tint: ModuleAccent.reposProjections.color,
                        tooltip: "Trace GitHub via gh"
                    ) {
                        viewModel.traceProjectWithGitHub(project: project)
                    }
                    .disabled(viewModel.isTracingGitHub || project.githubSlug == nil)

                    if project.projectionStatus != .offline {
                        IconActionButton(systemImage: "arrow.left.arrow.right", tooltip: "Pindah ke Storage Pool lain") {
                            viewModel.showMoveProjectSheet = true
                        }
                    }

                    Spacer()
                }

                Divider()

                // Projection detail
                VStack(alignment: .leading, spacing: 6) {
                    Text("Lokasi & Workspace Projection")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("Fisik: \(project.physicalPath)")
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                    if project.isExternal {
                        Text("Projection: \(project.workspaceProjectionPath)")
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    Text(project.projectionDetail)
                        .font(.caption)
                        .foregroundStyle(project.projectionStatus == .projectionConflict ? .red : .secondary)

                    if project.projectionStatus.isAutoHealable {
                        Button("Perbaiki Symlink Sekarang") {
                            viewModel.reconcileProjections(apply: true)
                        }
                        .buttonStyle(CapsuleActionButtonStyle(tint: .orange))
                    }
                }

                Divider()

                // Stale Policy
                VStack(alignment: .leading, spacing: 6) {
                    Text("Aktivitas & Ambang Stale Project")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("Tersentuh terakhir: \(project.lastTouchedDate.map { Self.dateFormatter.string(from: $0) } ?? "Belum tercatat")")
                        .font(.caption)
                    if let days = project.daysSinceTouched() {
                        Text("Usia idle: \(days) hari (batas: \(project.effectiveThresholdDays(defaultThresholdDays: viewModel.config.staleThresholdDays)) hari)")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(project.isStale(defaultThresholdDays: viewModel.config.staleThresholdDays) ? .orange : .secondary)
                    }

                    HStack {
                        let effective = project.effectiveThresholdDays(defaultThresholdDays: viewModel.config.staleThresholdDays)
                        Stepper("Ambang: \(effective) hari", value: Binding(
                            get: { effective },
                            set: { viewModel.setProjectStaleOverride(projectID: project.id, days: $0) }
                        ), in: 7...365)
                        .font(.caption)

                        if project.customStaleThresholdDays != nil {
                            Button("Reset") {
                                viewModel.setProjectStaleOverride(projectID: project.id, days: nil)
                            }
                            .font(.caption2)
                            .buttonStyle(.borderless)
                        }
                    }
                }

                if project.worktrees.count > 1 {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Worktrees (\(project.worktrees.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(project.worktrees) { wt in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(wt.branch)
                                    .font(.caption.weight(.medium))
                                Text(wt.path)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Divider()

                // Roadmap & Tracer gh
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Roadmap & GitHub Tracer (gh)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            viewModel.traceProjectWithGitHub(project: project)
                        } label: {
                            if viewModel.isTracingGitHub {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Trace gh", systemImage: "arrow.triangle.branch")
                                    .font(.caption)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(viewModel.isTracingGitHub || project.githubSlug == nil)
                    }

                    if let slug = project.githubSlug {
                        Text("GitHub: \(slug)")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Tidak ada remote origin GitHub.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if let trace = project.githubTrace {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                StatusPill(
                                    text: trace.isOfflineFallback ? "CACHE OFFLINE" : "GH SINKRON",
                                    color: trace.isOfflineFallback ? .secondary : ModuleAccent.healthLogs.color
                                )
                                if let rel = trace.latestReleaseTag {
                                    StatusPill(text: rel, color: ModuleAccent.reposProjections.color)
                                }
                            }
                            if let err = trace.errorMessage {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                            if !trace.openPRs.isEmpty {
                                Text("Pull Requests Terbuka (\(trace.openPRs.count)):")
                                    .font(.caption2.weight(.semibold))
                                ForEach(trace.openPRs.prefix(5)) { pr in
                                    Text("#\(pr.number) \(pr.title)")
                                        .font(.caption2)
                                        .lineLimit(1)
                                }
                            }
                            if !trace.openMilestones.isEmpty {
                                Text("Milestone GitHub:")
                                    .font(.caption2.weight(.semibold))
                                ForEach(trace.openMilestones) { ms in
                                    Text("• \(ms.title) (\(ms.closedIssues) tutup / \(ms.openIssues) buka)")
                                        .font(.caption2)
                                }
                            }
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                    }

                    if !project.localMilestones.isEmpty {
                        Text("ROADMAP.md Lokal (Offline-First):")
                            .font(.caption2.weight(.semibold))
                        ForEach(project.localMilestones) { ms in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(ms.title)
                                        .font(.caption2)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(ms.completedCount)/\(ms.totalCount)")
                                        .font(.caption2)
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                                if ms.totalCount > 0 {
                                    ProgressView(value: Double(ms.completedCount), total: Double(ms.totalCount))
                                        .tint(ModuleAccent.reposProjections.color)
                                        .controlSize(.mini)
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

@MainActor
final class MoveProjectFormState: ObservableObject {
    @Published var selectedTargetPoolID: UUID
    @Published var excludeBuildArtifacts: Bool

    init(initialPoolID: UUID, excludeBuildArtifacts: Bool) {
        self.selectedTargetPoolID = initialPoolID
        self.excludeBuildArtifacts = excludeBuildArtifacts
    }
}

struct MoveProjectSheetView: View {
    let project: IndexedProject
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var form: MoveProjectFormState

    init(project: IndexedProject, viewModel: AppViewModel) {
        self.project = project
        self.viewModel = viewModel
        let fallback = viewModel.config.storagePools.first(where: { $0.id != project.storagePoolID })?.id ?? project.storagePoolID
        self.form = MoveProjectFormState(initialPoolID: fallback, excludeBuildArtifacts: !project.isExternal)
    }

    var body: some View {
        let candidates = viewModel.snapshots.filter { $0.pool.id != project.storagePoolID && $0.targetMounted }
        VStack(alignment: .leading, spacing: 14) {
            Text("Pindah Storage Pool: \(project.name)")
                .font(.headline)
            Text("Dari \(project.storagePoolName) (\(project.physicalPath)). ProDock memverifikasi nol Active Holder, kapasitas tujuan, dan HEAD SHA via atomic swap.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if candidates.isEmpty {
                Text("Tidak ada Storage Pool tujuan lain yang sedang ter-mount saat ini.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                Picker("Storage Pool Tujuan:", selection: $form.selectedTargetPoolID) {
                    ForEach(candidates) { snap in
                        let freeStr = snap.targetSpace.map { " — bebas \(DiskSpaceInfo.formatBytes($0.freeBytes))" } ?? ""
                        Text("\(snap.pool.name) (\(snap.pool.mountPoint))\(freeStr)").tag(snap.pool.id)
                    }
                }

                Toggle("Lewati build cache (.next, dist, .turbo, target) saat menyalin", isOn: $form.excludeBuildArtifacts)
                    .font(.caption)
            }

            HStack {
                Spacer()
                Button("Batal") {
                    viewModel.showMoveProjectSheet = false
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())

                Button("Pindahkan Aman") {
                    if let targetPool = viewModel.config.storagePools.first(where: { $0.id == form.selectedTargetPoolID }) {
                        viewModel.moveProject(
                            project: project,
                            toPool: targetPool,
                            excludeBuildArtifacts: form.excludeBuildArtifacts
                        )
                    }
                    viewModel.showMoveProjectSheet = false
                }
                .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.reposProjections.color))
                .disabled(candidates.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 510)
    }

}

private func scratchBadgeColor(_ kind: ScratchRecommendationKind) -> Color {
    switch kind {
    case .safeTrashCandidate: return .orange
    case .supersededVersion: return .orange
    case .duplicateOfIndexedRepo: return ModuleAccent.contextRoadmap.color
    case .adoptToPool: return ModuleAccent.reposProjections.color
    case .reviewManual: return .secondary
    case .keepActiveProject: return ModuleAccent.healthLogs.color
    }
}

struct ScratchTrashPreviewSheetView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        let targets = viewModel.scratchSnapshot.items.filter { viewModel.selectedScratchIDs.contains($0.id) }
        let totalBytes = targets.reduce(Int64(0)) { $0 + $1.sizeBytes }

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "trash.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pratinjau Pemindahan ke macOS Trash")
                        .font(.headline)
                    Text("Aman & dapat dipulihkan via macOS Trash. ProDock memastikan nol Active Holder dan melindungi proyek aktif (<7 hari).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            List(targets) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.name)
                                .font(.caption.weight(.semibold))
                            StatusPill(text: item.recommendation.badgeText, color: scratchBadgeColor(item.recommendation))
                        }
                        Text(item.reasons.first ?? item.path)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(DiskSpaceInfo.formatBytes(item.sizeBytes))
                        .font(.system(.caption, design: .monospaced))
                        .monospacedDigit()
                }
            }
            .frame(height: 210)
            .cornerRadius(ConcentricRadius.inner)

            HStack {
                Text("Total akan dipindahkan ke Trash: \(DiskSpaceInfo.formatBytes(totalBytes))")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Batal") {
                    viewModel.showScratchTrashSheet = false
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())

                Button("Pindah ke Trash Sekarang") {
                    viewModel.trashSelectedScratchItems()
                }
                .buttonStyle(CapsuleActionButtonStyle(tint: .orange))
                .disabled(targets.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 540)
    }
}

struct ScratchInspectDetailSheetView: View {
    let detail: ScratchDetailInspection
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.title2)
                    .foregroundStyle(ModuleAccent.reposProjections.color)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(detail.item.name)
                            .font(.headline)
                        StatusPill(
                            text: "\(detail.item.recommendation.badgeText) \(detail.item.confidenceScore)%",
                            color: scratchBadgeColor(detail.item.recommendation)
                        )
                    }
                    Text("\(detail.item.path) · \(detail.item.fileCount) berkas · Usia \(detail.item.ageDays) hari")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if !detail.item.reasons.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(detail.item.reasons, id: \.self) { reason in
                        Text("• \(reason)")
                            .font(.caption)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: ConcentricRadius.inner).fill(Color(nsColor: .controlBackgroundColor)))
            }

            List(detail.topChildren) { child in
                HStack {
                    Image(systemName: child.isDirectory ? "folder.fill" : "doc")
                        .foregroundStyle(child.isIndexedDuplicate ? ModuleAccent.contextRoadmap.color : .secondary)
                    Text(child.name)
                        .font(.caption.weight(.medium))
                    if child.isIndexedDuplicate {
                        StatusPill(text: "SUDAH ADA DI REPO INDEX", color: ModuleAccent.contextRoadmap.color)
                    }
                    Spacer()
                    Text(DiskSpaceInfo.formatBytes(child.sizeBytes))
                        .font(.system(.caption2, design: .monospaced))
                        .monospacedDigit()
                }
            }
            .frame(height: 220)
            .cornerRadius(ConcentricRadius.inner)

            HStack {
                Text("Menampilkan \(detail.topChildren.count) dari \(detail.totalChildCount) isi langsung.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Tutup") {
                    viewModel.showScratchInspectSheet = false
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 540)
    }
}
