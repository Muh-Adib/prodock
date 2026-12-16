import AppKit
import SwiftUI
import ProDockCore

private func renderSnapshot(view: some View, size: NSSize, appearanceName: NSAppearance.Name, to url: URL) throws {
    let appearance = NSAppearance(named: appearanceName)
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.appearance = appearance

    let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    hosting.appearance = appearance
    hosting.frame = NSRect(origin: .zero, size: size)
    window.contentView = hosting
    window.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
    window.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
        throw NSError(domain: "ProDockSnapshot", code: 1, userInfo: [NSLocalizedDescriptionKey: "Gagal membuat bitmapImageRep"])
    }
    NSGraphicsContext.saveGraphicsState()
    if let appearance {
        appearance.performAsCurrentDrawingAppearance {
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
        }
    } else {
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
    }
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "ProDockSnapshot", code: 2, userInfo: [NSLocalizedDescriptionKey: "Gagal encode PNG"])
    }
    try pngData.write(to: url, options: .atomic)
}

MainActor.assumeIsolated {
    let args = Array(CommandLine.arguments.dropFirst())
    if let idx = args.firstIndex(of: "--render-ui-snapshots"), idx + 1 < args.count {
        let outDir = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let vm = AppViewModel(startTimers: false)

        let modules: [(SidebarSection, String)] = [
            (.drivesGuard, "drives-guard"),
            (.reposProjections, "repos-projections"),
            (.cacheArtifacts, "cache-artifacts"),
            (.contextRoadmap, "context-roadmap"),
            (.healthLogs, "health-logs")
        ]

        let mainSize = NSSize(width: 1040, height: 680)
        for (section, slug) in modules {
            vm.selectedSection = section
            let mainView = MainWorkspaceView(viewModel: vm)
            try? renderSnapshot(
                view: mainView,
                size: mainSize,
                appearanceName: .aqua,
                to: outDir.appendingPathComponent("\(slug)-light.png")
            )
            try? renderSnapshot(
                view: mainView,
                size: mainSize,
                appearanceName: .darkAqua,
                to: outDir.appendingPathComponent("\(slug)-dark.png")
            )
        }

        let popView = MenuBarPopoverView(viewModel: vm)
        let popSize = NSSize(width: 404, height: 520)
        try? renderSnapshot(
            view: popView,
            size: popSize,
            appearanceName: .aqua,
            to: outDir.appendingPathComponent("popover-light.png")
        )
        try? renderSnapshot(
            view: popView,
            size: popSize,
            appearanceName: .darkAqua,
            to: outDir.appendingPathComponent("popover-dark.png")
        )
        exit(0)
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
