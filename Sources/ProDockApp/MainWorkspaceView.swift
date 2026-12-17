import SwiftUI
import ProDockCore

struct MainWorkspaceView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        NavigationSplitView {
            sidebarView
                .navigationSplitViewColumnWidth(min: 220, ideal: 235, max: 270)
        } detail: {
            detailContent
        }
        .frame(minWidth: 900, minHeight: 580)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if viewModel.ioBudgetState.activeJobName != nil {
                    ProgressView()
                        .controlSize(.small)
                        .help(viewModel.ioBudgetState.activeJobName ?? "")
                }
                IconActionButton(
                    systemImage: "arrow.clockwise",
                    tooltip: "Refresh status semua Storage Pool & indeks"
                ) {
                    viewModel.refreshNow(triggerRepoScan: viewModel.selectedSection == .reposProjections)
                }
                IconActionButton(
                    systemImage: "gearshape",
                    tooltip: "Pengaturan ProDock"
                ) {
                    viewModel.showSettingsSheet = true
                }
            }
        }
        .sheet(isPresented: $viewModel.showAddPoolSheet) {
            AddPoolSheetView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showSettingsSheet) {
            SettingsSheetView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showOnboardingSheet) {
            OnboardingSheetView(viewModel: viewModel)
        }
        .background(keyboardShortcutsLayer)
    }

    private var keyboardShortcutsLayer: some View {
        ZStack {
            ForEach(Array(SidebarSection.allCases.enumerated()), id: \.element.id) { index, section in
                Button("") {
                    viewModel.selectedSection = section
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                .hidden()
            }
            Button("") {
                viewModel.refreshNow(triggerRepoScan: viewModel.selectedSection == .reposProjections)
            }
            .keyboardShortcut("r", modifiers: .command)
            .hidden()

            Button("") {
                viewModel.showSettingsSheet = true
            }
            .keyboardShortcut(",", modifiers: .command)
            .hidden()
        }
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }

    private var sidebarView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: ConcentricRadius.inner)
                        .fill(ModuleAccent.drivesGuard.color.opacity(0.16))
                        .frame(width: 30, height: 30)
                    Image(systemName: "externaldrive.fill.badge.checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(ModuleAccent.drivesGuard.color)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("ProDock")
                        .font(.subheadline.weight(.bold))
                    Text("v0.7")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            List(SidebarSection.allCases, selection: Binding(
                get: { Optional(viewModel.selectedSection) },
                set: { if let sec = $0 { viewModel.selectedSection = sec } }
            )) { section in
                let isSelected = viewModel.selectedSection == section
                HStack(spacing: 8) {
                    Image(systemName: isSelected ? section.filledIcon : section.outlineIcon)
                        .foregroundStyle(section.accent.color)
                        .frame(width: 18)
                    Text(section.title)
                        .font(.callout)
                    Spacer()
                    if section == .reposProjections && viewModel.projectionIssuesCount > 0 {
                        StatusPill(
                            text: "\(viewModel.projectionIssuesCount)",
                            color: viewModel.conflictCount > 0 ? .red : .orange
                        )
                    } else if section == .cacheArtifacts && !viewModel.cacheSnapshot.artifacts.isEmpty {
                        StatusPill(
                            text: "\(viewModel.cacheSnapshot.artifacts.count)",
                            color: ModuleAccent.cacheArtifacts.color
                        )
                    } else if let badge = section.milestoneBadge {
                        StatusPill(text: badge, color: .secondary)
                    }
                }
                .padding(.vertical, 3)
                .tag(section)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                if let internalSnap = viewModel.internalSnapshot, let sp = internalSnap.targetSpace {
                    HStack {
                        Image(systemName: "internaldrive")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Internal Mac")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text(DiskSpaceInfo.formatBytes(sp.freeBytes))
                            .font(.system(.caption2, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(internalSnap.isLowSpace ? .red : .secondary)
                    }
                }

                HStack(spacing: 6) {
                    Circle()
                        .fill(viewModel.ioBudgetState.activeJobName != nil ? ModuleAccent.drivesGuard.color : ModuleAccent.healthLogs.color)
                        .frame(width: 7, height: 7)
                    Text(viewModel.ioBudgetState.activeJobName ?? "I/O Budget: Menganggur")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch viewModel.selectedSection {
        case .drivesGuard:
            DrivesGuardView(viewModel: viewModel)
        case .reposProjections:
            ReposProjectionsView(viewModel: viewModel)
        case .cacheArtifacts:
            CacheArtifactsView(viewModel: viewModel)
        case .contextRoadmap:
            ContextRoadmapView(viewModel: viewModel)
        case .healthLogs:
            HealthAndLogsView(viewModel: viewModel)
        }
    }
}

struct MilestoneRoadmapView: View {
    let title: String
    let milestone: String
    let accent: ModuleAccent
    let description: String
    let configSummary: String
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.title2.weight(.bold))
                StatusPill(text: milestone, color: accent.color)
            }

            Text(description)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 640, alignment: .leading)

            HStack {
                Text(configSummary)
                    .font(.system(.caption, design: .monospaced))
                Spacer()
                Button("Ubah Pengaturan") {
                    viewModel.showSettingsSheet = true
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }
            .padding(14)
            .frame(maxWidth: 640)
            .background(RoundedRectangle(cornerRadius: ConcentricRadius.outer).fill(Color(nsColor: .controlBackgroundColor)))

            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AtmosphericBackground(accent: accent.color))
    }
}
