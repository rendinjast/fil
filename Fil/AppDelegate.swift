import AppKit
import FilCore
import Observation
import SwiftUI

/// Everything the popover shows, owned here so closing the popover keeps its state.
@MainActor
@Observable
final class AppModel {
    let account = AccountSession { url in
        _ = NSWorkspace.shared.open(url)
    }
    let puzzles = PuzzleSession(
        scopedPuzzleProvider: { token, scope in
            try await PuzzleSession.firstPuzzle(token: token, scope: scope)
        },
        scopedNextProvider: { token, scope in
            try await PuzzleSession.freshPuzzle(token: token, scope: scope)
        }
    )
    let lobby = LobbySession()
    let games = GameSession()
    var tab: PopoverTab = .games

    init() {
        // Read when a pawn reaches the last rank, so a change in Settings applies without a restart.
        games.defaultPromotion = {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: SettingsKeys.autoPromote) as? Bool ?? true else { return nil }
            let piece = PromotionPiece(rawValue: defaults.string(forKey: SettingsKeys.promotionPiece) ?? "")
            return (piece ?? .queen).kind
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?
    /// Closes the popover when a click lands in another app. Only installed while the user wants
    /// a click outside to dismiss it.
    private var outsideClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        makePopover()
        makeStatusItem()
        watchForMyTurn()
        // The first sound of the process starts the audio output, which takes a few hundred
        // milliseconds. Pay that here so it does not land on the first move.
        BoardSoundPlayer.prime()
    }

    // MARK: - Menu bar icon

    private func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "Fil"

        if let button = item.button {
            button.image = Self.statusImage(showingTurnDot: false)
            button.target = self
            button.action = #selector(togglePopover)
            button.setAccessibilityLabel("Fil")
        }

        statusItem = item
    }

    /// The menu bar icon: the Fil bishop as a template glyph, with an orange dot in its corner
    /// while it is this account's move and the popover is closed, so an ongoing game is not missed.
    private static func statusImage(showingTurnDot: Bool) -> NSImage {
        var base: NSImage
        if let glyph = NSImage(named: "MenuBarGlyph") {
            // A copy, so the cached catalog image is not resized for everyone else.
            let sized = glyph.copy() as! NSImage
            sized.size = NSSize(width: 18, height: 18)
            sized.isTemplate = true
            base = sized
        } else {
            base = NSImage(
                systemSymbolName: "checkerboard.rectangle",
                accessibilityDescription: nil
            ) ?? NSImage()
        }

        guard showingTurnDot else { return base }

        // Not a template image, because the dot carries its own color. The glyph is tinted in
        // the label color inside a drawing handler, so it still follows the menu bar appearance.
        let image = NSImage(size: base.size, flipped: false) { rect in
            base.draw(in: rect)
            NSColor.labelColor.setFill()
            rect.fill(using: .sourceAtop)

            NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.maxX - 8, y: rect.minY, width: 8, height: 8)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    /// Whether a live game is waiting for this account to move.
    private var isMyTurn: Bool {
        guard case .playing(let game) = model.games.state else { return false }
        return game.isMyTurn
    }

    private func updateTurnDot() {
        guard let button = statusItem?.button else { return }
        let showDot = isMyTurn && !popover.isShown
        button.image = Self.statusImage(showingTurnDot: showDot)
        button.setAccessibilityLabel(showDot ? "Fil — your move" : "Fil")
    }

    /// `GameSession` is observable, so each move re-runs this: the tracking is one-shot and is
    /// set up again after every change.
    private func watchForMyTurn() {
        withObservationTracking {
            _ = model.games.state
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.updateTurnDot()
                self?.watchForMyTurn()
            }
        }
    }

    // MARK: - Popover

    private func makePopover() {
        let content = MenuBarContentView(
            account: model.account,
            puzzles: model.puzzles,
            lobby: model.lobby,
            games: model.games,
            tab: Binding(
                get: { self.model.tab },
                set: { self.model.tab = $0 }
            ),
            onOpenSettings: { [weak self] in self?.openSettings() }
        )

        let controller = NSHostingController(rootView: content)
        // The window keeps the exact popover size set on every open. Following the content's
        // ideal size instead lets the loading spinners shrink it, which shifts the header around
        // until the pages have loaded.
        controller.sizingOptions = []
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }

        guard let button = statusItem?.button else { return }
        let size = PopoverSize(rawValue: UserDefaults.standard.string(forKey: SettingsKeys.popoverSize) ?? "")
            ?? .regular
        popover.contentSize = NSSize(width: size.width, height: size.height)
        applyDismissBehavior()
        // The activation must ignore other apps: while the app stays inactive, a transient
        // popover never notices the click that should dismiss it.
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Showing the popover does not focus it on its own, so the first click would otherwise
        // only bring the window forward.
        popover.contentViewController?.view.window?.makeKey()
        updateTurnDot()
    }

    /// Clicking outside closes the popover unless the user asked to keep it open. The monitor is
    /// a safety net: status item clicks are local to this app, so they cannot race the toggle.
    private func applyDismissBehavior() {
        let keepsOpen = UserDefaults.standard.bool(forKey: SettingsKeys.keepOpenWhenClickingOutside)
        popover.behavior = keepsOpen ? .applicationDefined : .transient
        if keepsOpen {
            removeOutsideClickMonitor()
            return
        }

        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.popover.isShown else { return }
                self.popover.performClose(nil)
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
    }

    private func openSettings() {
        popover.performClose(nil)
        NSApp.activate()

        if let settingsWindow {
            settingsWindow.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 412, height: 620),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Fil Settings"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView(account: model.account))
        window.minSize = NSSize(width: 412, height: 480)
        window.center()
        window.makeKeyAndOrderFront(nil)
        settingsWindow = window
    }
}

extension AppDelegate: NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
        removeOutsideClickMonitor()
        updateTurnDot()
    }
}

