import SwiftUI
import AppKit
import GitLabIndicatorCore

@main
struct GitLabIndicatorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // No MenuBarExtra scene: the status item and its popover are
        // owned by AppDelegate (AppKit NSStatusItem + NSPopover).
        // SwiftUI's MenuBarExtra window did not reliably present the
        // panel on click in 0.3.0-0.4.0 (live check 16.12.2026):
        // the label image is redrawn on every animation tick, which
        // interferes with the extra's window presentation. AppKit
        // gives direct control: click toggles the popover, the icon
        // image updates independently.
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var settingsWindow: NSWindow?
    private var imageTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.openSettingsHandler = { [weak self] in
            self?.openSettings()
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.imagePosition = .imageOnly
        statusItem = item

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        let hosting = NSHostingController(rootView: PanelView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        self.popover = popover

        updateStatusImage()
        // The icon animates (building arc, blink) on the model's
        // 250 ms tick; redrawing the status image on the same
        // cadence keeps tray and panel in sync.
        imageTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateStatusImage()
            }
        }
    }

    @objc private func statusItemClicked() {
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        model.expandAllProjects()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    private func openSettings() {
        popover?.performClose(nil)
        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsView(model: model))
            let window = NSWindow(contentViewController: hosting)
            window.title = "Настройки"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 440, height: 640))
            window.contentMinSize = NSSize(width: 440, height: 480)
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Tray icon: one 18 pt circle per project, worst state each.
    /// Empty configuration shows one gray circle.
    private func updateStatusImage() {
        guard let button = statusItem?.button else { return }
        let diameter = CGFloat(TrayCircle.diameter)
        let spacing: CGFloat = 3
        let height: CGFloat = 22
        let states: [RepoState?] = model.config.projects.isEmpty
            ? [nil]
            : model.config.projects.map { model.projectState($0) }
        let width = CGFloat(states.count) * diameter + CGFloat(max(0, states.count - 1)) * spacing
        let blinkEnabled = model.config.blinkEnabled
        let blinkPhaseOn = model.blinkPhaseOn
        let showSymbol = model.config.stateSymbolsEnabled
        let rotation = CGFloat(model.arcRotation)
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            for (index, state) in states.enumerated() {
                let rect = NSRect(
                    x: CGFloat(index) * (diameter + spacing),
                    y: (height - diameter) / 2,
                    width: diameter,
                    height: diameter
                )
                let alpha: CGFloat = (state == .building && blinkEnabled && !blinkPhaseOn) ? 0.25 : 1.0
                StateCircleDrawing.draw(in: rect, state: state, showSymbol: showSymbol, alpha: alpha, rotation: rotation)
            }
            return true
        }
        image.isTemplate = false
        button.image = image
    }
}
