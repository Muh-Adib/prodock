import SwiftUI
import AppKit
import ProDockCore

struct ContextRoadmapView: View {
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
        .background(AtmosphericBackground(accent: ModuleAccent.contextRoadmap.color))
        .onAppear {
            if viewModel.contextAudits.isEmpty {
                viewModel.auditAllProjectContexts()
            }
            if viewModel.activeHandoff == nil, let project = viewModel.contextSelectedProject {
                viewModel.generateHandoff(for: project)
            }
        }
        .sheet(isPresented: $viewModel.showArchivePreviewSheet) {
            ArchivePreviewSheetView(viewModel: viewModel)
        }
    }

    // MARK: - Header & Metrics

    private var headerStage: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Context & Roadmap")
                    .font(.title2.weight(.bold))
                Text("Project Context satu pintu (AGENTS.md), Resume Point lokal + fallback deterministik, dan Session Archive.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            IconActionButton(
                systemImage: "bolt.shield",
                activeImage: "bolt.shield.fill",
                isActive: viewModel.claudeHookInstalled,
                tint: ModuleAccent.healthLogs.color,
                tooltip: viewModel.claudeHookInstalled
                    ? "Hook Stop Claude Code aktif (klik untuk melepas)"
                    : "Pasang Hook Stop Claude Code agar Resume Point tercatat otomatis"
            ) {
                viewModel.toggleClaudeStopHook()
            }

            if viewModel.contextSubTab == .sessionArchive {
                Button {
                    viewModel.scanAgentSessions()
                } label: {
                    if viewModel.isScanningSessions {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Memindai...")
                        }
                    } else {
                        Label("Pindai Sesi", systemImage: "magnifyingglass")
                    }
                }
                .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.contextRoadmap.color))
                .disabled(viewModel.isScanningSessions)
            } else {
                Button {
                    viewModel.auditAllProjectContexts()
                } label: {
                    Label("Audit Context", systemImage: "checkmark.shield")
                }
                .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.contextRoadmap.color))
            }
        }
    }

    private var metricsRow: some View {
        HStack(spacing: 12) {
            let healthyCount = viewModel.contextAudits.filter { $0.health == .healthy }.count
            let totalAudits = max(viewModel.contextAudits.count, viewModel.repoIndex.projects.count)

            MetricTile(
                title: "Project Context",
                value: "\(healthyCount) / \(totalAudits)",
                subtitle: viewModel.contextAudits.contains(where: { !$0.trackedForbiddenFiles.isEmpty })
                    ? "Ada berkas lokal terdeteksi git!"
                    : "0 berkas sesi/resume bocor ke repo",
                systemImage: "doc.text",
                tint: ModuleAccent.contextRoadmap.color
            )

            let tokenEstimate = viewModel.activeHandoff?.estimatedTokens ?? 0
            let withinBudget = viewModel.activeHandoff?.withinBudget ?? true
            MetricTile(
                title: "Context Budget",
                value: viewModel.activeHandoff != nil ? "~\(tokenEstimate) tok" : "Siap",
                subtitle: withinBudget
                    ? "Terbatas Tier 1–3 (hemat jendela konteks)"
                    : "Melebihi anggaran default",
                systemImage: "gauge.medium",
                tint: withinBudget ? ModuleAccent.healthLogs.color : .orange
            )

            MetricTile(
                title: "Agent Sessions",
                value: DiskSpaceInfo.formatBytes(viewModel.sessionIndex.activeInternalBytes),
                subtitle: "\(viewModel.sessionIndex.sessions.count) terindeks · Arsip \(DiskSpaceInfo.formatBytes(viewModel.sessionIndex.archivedBytes))",
                systemImage: "tray.2",
                tint: ModuleAccent.reposProjections.color
            )
        }
    }

    private var subTabBar: some View {
        HStack(spacing: 6) {
            ForEach(ContextSubTab.allCases) { tab in
                let isSelected = viewModel.contextSubTab == tab
                Button {
                    viewModel.contextSubTab = tab
                    if tab == .sessionArchive && viewModel.sessionIndex.sessions.isEmpty {
                        viewModel.scanAgentSessions()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isSelected ? tab.filledIcon : tab.outlineIcon)
                            .font(.system(size: 12, weight: .semibold))
                        Text(tab.title)
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(isSelected ? ModuleAccent.contextRoadmap.color.opacity(0.16) : Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        Capsule()
                            .stroke(isSelected ? ModuleAccent.contextRoadmap.color.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
                    )
                    .foregroundStyle(isSelected ? ModuleAccent.contextRoadmap.color : .secondary)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var subTabContent: some View {
        switch viewModel.contextSubTab {
        case .handoff:
            handoffTabView
        case .auditRoadmap:
            auditRoadmapTabView
        case .sessionArchive:
            sessionArchiveTabView
        }
    }

    // MARK: - Sub-Tab 1: Handoff & Resume

    private var handoffTabView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "folder")
                        .foregroundStyle(ModuleAccent.contextRoadmap.color)
                    Picker("Project:", selection: Binding(
                        get: { viewModel.selectedProjectID ?? viewModel.repoIndex.projects.first?.id ?? "" },
                        set: { newID in
                            viewModel.selectedProjectID = newID
                            if let p = viewModel.repoIndex.projects.first(where: { $0.id == newID }) {
                                viewModel.generateHandoff(for: p)
                            }
                        }
                    )) {
                        ForEach(viewModel.repoIndex.projects) { proj in
                            Text("\(proj.name) (\(proj.branch))").tag(proj.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 320)

                    Spacer()

                    if let proj = viewModel.contextSelectedProject {
                        IconActionButton(
                            systemImage: "arrow.triangle.2.circlepath",
                            tooltip: "Bangun Ulang Fallback Deterministik (tanpa LLM)"
                        ) {
                            viewModel.buildDeterministicFallback(for: proj)
                        }

                        IconActionButton(
                            systemImage: "doc.text",
                            tooltip: "Buka AGENTS.md Project"
                        ) {
                            let url = URL(fileURLWithPath: proj.physicalPath).appendingPathComponent("AGENTS.md")
                            if FileManager.default.fileExists(atPath: url.path) {
                                NSWorkspace.shared.open(url)
                            }
                        }

                        Button {
                            viewModel.copyHandoffPromptToClipboard()
                        } label: {
                            Label("Salin Handoff ('Teruskan')", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.contextRoadmap.color))
                        .disabled(viewModel.activeHandoff == nil)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: ConcentricRadius.outer).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: ConcentricRadius.outer).stroke(Color.primary.opacity(0.08), lineWidth: 1))

                if let bundle = viewModel.activeHandoff {
                    let rp = bundle.resumePoint
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text("Resume Point")
                                .font(.headline)
                            StatusPill(
                                text: rp.source.badgeText,
                                color: rp.source == .agentWritten ? ModuleAccent.healthLogs.color : ModuleAccent.contextRoadmap.color
                            )
                            StatusPill(
                                text: "\(bundle.totalChars) char · ~\(bundle.estimatedTokens) token",
                                color: bundle.withinBudget ? ModuleAccent.reposProjections.color : .orange
                            )
                            Spacer()
                            Text("Branch: \(rp.branch) @ \(String(rp.headSHA.prefix(8)))")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        if let milestone = rp.activeMilestoneTitle {
                            HStack(spacing: 6) {
                                Image(systemName: "flag")
                                    .font(.caption)
                                    .foregroundStyle(ModuleAccent.contextRoadmap.color)
                                Text("Milestone Aktif: \(milestone)")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }

                        Text(rp.completedSummary)
                            .font(.callout)

                        if !rp.nextSteps.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Langkah Berikutnya")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                                ForEach(rp.nextSteps, id: \.self) { step in
                                    HStack(alignment: .top, spacing: 6) {
                                        Text("•")
                                        Text(step).font(.caption)
                                    }
                                }
                            }
                        }

                        if !rp.dirtyFiles.isEmpty {
                            Text("Perubahan lokal: \(rp.dirtyFiles.count) berkas • Mirror lokal (gitignored): \(rp.mirrorFilePath)")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: ConcentricRadius.outer).fill(Color(nsColor: .controlBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: ConcentricRadius.outer).stroke(Color.primary.opacity(0.08), lineWidth: 1))

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Pratinjau Paket Handoff Berlapis (Tier 1 → Tier 2 → Tier 3)")
                                .font(.headline)
                            Spacer()
                            StatusPill(text: "\(bundle.tier3Excerpts.count) cuplikan arsip", color: .secondary)
                        }

                        ScrollView {
                            Text(bundle.promptText)
                                .font(.system(.caption, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(10)
                        }
                        .frame(height: 210)
                        .background(RoundedRectangle(cornerRadius: ConcentricRadius.inner).fill(Color(nsColor: .textBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: ConcentricRadius.inner).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: ConcentricRadius.outer).fill(Color(nsColor: .controlBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: ConcentricRadius.outer).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                } else {
                    Text("Pilih project di atas untuk menyusun paket Handoff & Resume Point.")
                        .foregroundStyle(.secondary)
                        .padding(24)
                }
            }
            .padding(20)
        }
    }

    // MARK: - Sub-Tab 2: Project Context Audit & Roadmap

    private var auditRoadmapTabView: some View {
        List(viewModel.contextAudits) { audit in
            HStack(spacing: 12) {
                Image(systemName: audit.health == .healthy ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(audit.health == .healthy ? ModuleAccent.healthLogs.color : .orange)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(audit.projectName)
                            .font(.subheadline.weight(.semibold))
                        StatusPill(
                            text: audit.health.badgeText,
                            color: audit.health == .healthy ? ModuleAccent.healthLogs.color : .orange
                        )
                        if audit.hasGlossaryMD {
                            StatusPill(text: "GLOSSARY", color: ModuleAccent.reposProjections.color)
                        }
                        if audit.hasRoadmapMD {
                            StatusPill(text: "ROADMAP", color: ModuleAccent.contextRoadmap.color)
                        }
                        if audit.hasADRDirectory {
                            StatusPill(text: "ADR (\(audit.adrCount))", color: .secondary)
                        }
                        if !audit.trackedForbiddenFiles.isEmpty {
                            StatusPill(text: "BOCOR GIT!", color: .red)
                        }
                    }

                    if !audit.issues.isEmpty {
                        Text(audit.issues.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Text("0 berkas Resume/Session ter-track Git · \(audit.physicalPath)")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if let proj = viewModel.repoIndex.projects.first(where: { $0.id == audit.projectID }) {
                    if audit.health != .healthy {
                        IconActionButton(
                            systemImage: "wand.and.stars",
                            tooltip: "Buat AGENTS.md & .git/info/exclude"
                        ) {
                            viewModel.initializeProjectContext(for: proj)
                        }
                    }
                    IconActionButton(
                        systemImage: "arrow.forward.circle",
                        tooltip: "Susun Handoff Project Ini"
                    ) {
                        viewModel.selectedProjectID = proj.id
                        viewModel.contextSubTab = .handoff
                        viewModel.generateHandoff(for: proj)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
    }

    // MARK: - Sub-Tab 3: Session Archive & Search

    private var sessionArchiveTabView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Cari potongan konteks / session lama (bekerja offline)...", text: $viewModel.sessionSearchQuery)
                        .textFieldStyle(.plain)
                        .onChange(of: viewModel.sessionSearchQuery) { _, _ in
                            viewModel.searchSessions()
                        }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: ConcentricRadius.inner).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: ConcentricRadius.inner).stroke(Color.primary.opacity(0.1), lineWidth: 1))

                let staleThreshold = viewModel.config.staleThresholdDays
                IconActionButton(
                    systemImage: "clock.arrow.circlepath",
                    tooltip: "Pilih semua sesi >= \(staleThreshold) hari di internal"
                ) {
                    viewModel.selectArchivableSessions(olderThanDays: staleThreshold)
                }

                if !viewModel.selectedSessionIDs.isEmpty {
                    IconActionButton(
                        systemImage: "xmark.circle",
                        tooltip: "Bersihkan Pilihan"
                    ) {
                        viewModel.selectedSessionIDs.removeAll()
                    }
                }

                Picker("Tujuan:", selection: $viewModel.archiveDestinationPoolID) {
                    ForEach(viewModel.externalSnapshots.filter(\.targetMounted)) { snap in
                        Text(snap.pool.name).tag(Optional(snap.pool.id))
                    }
                }
                .frame(width: 150)

                Button {
                    viewModel.showArchivePreviewSheet = true
                } label: {
                    Label("Arsipkan (\(viewModel.selectedSessionIDs.count))", systemImage: "archivebox")
                }
                .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.reposProjections.color))
                .disabled(viewModel.selectedSessionIDs.isEmpty || viewModel.archiveDestinationPoolID == nil || viewModel.isArchivingSessions)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            Divider()

            if !viewModel.sessionSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                List(viewModel.sessionSearchHits) { hit in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: hit.agentKind.iconName)
                                .foregroundStyle(ModuleAccent.contextRoadmap.color)
                            Text(hit.title)
                                .font(.subheadline.weight(.semibold))
                            StatusPill(
                                text: hit.isArchived ? "ARSIP SSD" : "INTERNAL",
                                color: hit.isArchived ? ModuleAccent.reposProjections.color : ModuleAccent.healthLogs.color
                            )
                            if let proj = hit.inferredProjectName {
                                StatusPill(text: proj, color: .secondary)
                            }
                            Spacer()
                            Text("Skor \(hit.score)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(hit.matchedSnippet)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            } else {
                List(viewModel.sessionIndex.sessions.prefix(150)) { session in
                    HStack(spacing: 12) {
                        Button {
                            viewModel.toggleSessionSelection(session.id)
                        } label: {
                            Image(systemName: viewModel.selectedSessionIDs.contains(session.id) ? "checkmark.square.fill" : "square")
                                .font(.system(size: 16))
                                .foregroundStyle(viewModel.selectedSessionIDs.contains(session.id) ? ModuleAccent.contextRoadmap.color : .secondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(session.isArchived)

                        Image(systemName: session.agentKind.iconName)
                            .foregroundStyle(ModuleAccent.contextRoadmap.color)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(session.title)
                                    .font(.subheadline.weight(.semibold))
                                StatusPill(
                                    text: session.isArchived ? "DIARSIPKAN" : "INTERNAL",
                                    color: session.isArchived ? ModuleAccent.reposProjections.color : .secondary
                                )
                                if let proj = session.inferredProjectName {
                                    StatusPill(text: proj, color: ModuleAccent.contextRoadmap.color)
                                }
                            }
                            Text(session.previewExcerpt.isEmpty ? session.originalPath : session.previewExcerpt)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(DiskSpaceInfo.formatBytes(session.sizeBytes))
                                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                .monospacedDigit()
                            Text("\(session.ageDays) hari")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
    }
}

struct ArchivePreviewSheetView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        let targets = viewModel.sessionIndex.sessions.filter { viewModel.selectedSessionIDs.contains($0.id) && !$0.isArchived }
        let totalBytes = targets.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let destPoolName = viewModel.config.storagePools.first(where: { $0.id == viewModel.archiveDestinationPoolID })?.name ?? "SSD Eksternal"

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "archivebox.fill")
                    .font(.title2)
                    .foregroundStyle(ModuleAccent.reposProjections.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pratinjau Session Archive")
                        .font(.headline)
                    Text("\(targets.count) sesi akan dipindahkan dari disk internal ke \(destPoolName). Indeks pencarian tetap tersimpan lokal.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            List(targets) { s in
                HStack {
                    Text("[\(s.agentKind.displayName)] \(s.title)")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text(DiskSpaceInfo.formatBytes(s.sizeBytes))
                        .font(.system(.caption, design: .monospaced))
                        .monospacedDigit()
                }
            }
            .frame(height: 200)
            .cornerRadius(ConcentricRadius.inner)

            HStack {
                Text("Ruang internal akan dibebaskan: \(DiskSpaceInfo.formatBytes(totalBytes))")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Batal") {
                    viewModel.showArchivePreviewSheet = false
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())

                Button("Arsipkan Sekarang") {
                    viewModel.archiveSelectedSessions()
                }
                .buttonStyle(CapsuleActionButtonStyle(tint: ModuleAccent.reposProjections.color))
                .disabled(targets.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
