// The attention pill: a small panel near the top of the screen that says which app wanted your attention.
// It never takes focus itself (a non-activating panel), so it can't do the very thing Keepfront prevents.

import AppKit
import SwiftUI

@MainActor
final class PillController {
    private let engine: Engine
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    private var hovering = false
    private var hideGeneration = 0
    private var lastAnnounced: (AppKey, Int)?
    var onRuleChange: () -> Void = {}

    static let visibleSeconds: Double = 6

    init(engine: Engine) { self.engine = engine }

    var isShowing: Bool { panel?.isVisible == true }

    /// Shows or refreshes the pill. `announce` is for a new block (VoiceOver speaks it once).
    func show(announce: Bool = true) {
        guard let first = engine.queue.first else { hide(); return }
        hideGeneration &+= 1
        hovering = false
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let host = NSHostingView(rootView: PillView(engine: engine, hover: { [weak self] in self?.setHover($0) },
                                                    done: { [weak self] in self?.hide() }))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        let size = host.fittingSize
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            let vf = screen.visibleFrame
            panel.setFrame(NSRect(x: vf.midX - size.width / 2, y: vf.maxY - size.height - 10, width: size.width, height: size.height), display: true)
        }
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !panel.isVisible {
            panel.alphaValue = animate ? 0 : 1
            panel.orderFrontRegardless()
            if animate { NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 } }
        } else {
            panel.alphaValue = 1   // it may have been mid-fade
            panel.orderFrontRegardless()
        }
        if announce, lastAnnounced.map({ $0.0 != first.key || $0.1 != first.tries }) ?? true {
            lastAnnounced = (first.key, first.tries)
            self.announce(first)
        }
        scheduleHide()
    }

    private func announce(_ item: Attention) {
        let text = item.flapping ? "\(item.name) keeps coming forward. Keepfront held it back."
            : "\(item.name) wanted your attention. Press Control Option Space to go to it."
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func setHover(_ on: Bool) {
        hovering = on
        if on { hideWork?.cancel() } else { scheduleHide() }
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.hovering else { return }
            self.hide()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + PillController.visibleSeconds, execute: work)
    }

    func hide() {
        hideWork?.cancel()
        hovering = false
        guard let panel, panel.isVisible else { return }
        hideGeneration &+= 1
        let generation = hideGeneration
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.orderOut(nil)
        } else {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.35; panel.animator().alphaValue = 0 },
                                                 completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    // A newer show() won; don't take its pill away.
                    if self?.hideGeneration == generation { panel.orderOut(nil) }
                }
            })
        }
    }

    private func makePanel() -> NSPanel {
        let p = PillPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 64),
                          styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        p.isFloatingPanel = true
        p.level = .statusBar
        // Every desktop Space, but never a full-screen app's Space.
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenNone, .stationary, .ignoresCycle]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.isReleasedWhenClosed = false
        p.setAccessibilityRole(.popover)
        p.setAccessibilityLabel("Keepfront")
        return p
    }
}

/// Never becomes key or main, so clicking it doesn't take focus from the app you're in.
final class PillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct PillView: View {
    let engine: Engine
    let hover: (Bool) -> Void
    let done: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if let item = engine.queue.first {
            HStack(spacing: 12) {
                AppIcon(key: item.key, pid: item.pid).frame(width: 32, height: 32).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.flapping ? "\(item.name) keeps coming forward" : "\(item.name) wanted your attention")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle(item))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .layoutPriority(1)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 4)
                if item.flapping {
                    Button("Never") { engine.setRule(.never, for: item.key, name: item.name); engine.dismiss(item.key); finish() }
                        .help("Only let \(item.name) come forward when you click it, ⌘-Tab to it or press \(GoShortcut.label)")
                } else {
                    Button("Always Allow") { engine.setRule(.allow, for: item.key, name: item.name); finish() }
                        .help("Let \(item.name) come forward whenever it likes")
                }
                Button { engine.go(item.key); finish() } label: {
                    Text("Go").frame(minWidth: 28)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .help("Switch to \(item.name) (\(GoShortcut.label))")
                .accessibilityLabel("Go to \(item.name)")
                Button { engine.dismiss(item.key); finish() } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
            .controlSize(.small)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(width: 500)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(contrast == .increased ? Color.primary.opacity(0.6) : Theme.accent.opacity(0.35), lineWidth: contrast == .increased ? 1.5 : 1))
            .onHover(perform: hover)
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }

    private func subtitle(_ item: Attention) -> String {
        var parts: [String] = []
        if !engine.canRestore { parts.append("macOS didn’t let Keepfront switch back") } else { parts.append(item.reason.label) }
        if item.flapping { parts.append("\(item.tries) tries · Never is suggested") } else if item.tries > 1 { parts.append("\(item.tries) tries") }
        let more = engine.queue.items.count - 1
        if more > 0 { parts.append("+\(more) more") }
        return parts.joined(separator: " · ")
    }

    private func finish() {
        if engine.queue.isEmpty { done() }
    }
}

/// An app's icon by pid when running, else by its bundle id or path.
struct AppIcon: View {
    let key: AppKey
    var pid: Int32 = 0

    var body: some View {
        Image(nsImage: IconCache.icon(for: key, pid: pid)).resizable().interpolation(.high)
    }
}

@MainActor
enum IconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(for key: AppKey, pid: Int32 = 0) -> NSImage {
        if let hit = cache[key.raw] { return hit }
        var image: NSImage?
        if pid > 0, let app = NSRunningApplication(processIdentifier: pid) { image = app.icon }
        if image == nil {
            if key.raw.hasPrefix("/") {
                image = NSWorkspace.shared.icon(forFile: key.raw)
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: key.raw) {
                image = NSWorkspace.shared.icon(forFile: url.path)
            }
        }
        #if SNAPSHOT
        if image == nil { image = DemoIcons.icon(for: key) }
        #endif
        let result = image ?? NSWorkspace.shared.icon(for: .application)
        cache[key.raw] = result
        return result
    }
}
