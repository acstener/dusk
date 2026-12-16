import AppKit
import SwiftUI

final class HUDState: ObservableObject {
    @Published var level: Double = 0.5
    @Published var extraDim = false
}

/// A small glass pill in the top-right corner, like Tahoe's own volume/brightness HUD.
@MainActor
final class HUD {
    private let state = HUDState()
    private var panel: NSPanel?
    private var hideTimer: Timer?
    private let size = NSSize(width: 240, height: 48)

    func show(level: Double, extraDim: Bool, on screen: NSScreen) {
        let panel = self.panel ?? makePanel()
        let animate = panel.isVisible
        withAnimation(animate ? .easeOut(duration: 0.12) : nil) {
            state.level = level
            state.extraDim = extraDim
        }
        let vf = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: vf.maxX - size.width - 14, y: vf.maxY - size.height - 10))
        if !panel.isVisible || panel.alphaValue < 1 {
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
        }
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 1.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }

    private func hide() {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; panel.animator().alphaValue = 0 }) {
            MainActor.assumeIsolated { if panel.alphaValue == 0 { panel.orderOut(nil) } }
        }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.alphaValue = 0
        let host = NSHostingView(rootView: HUDView(state: state).frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        p.contentView = host
        panel = p
        return p
    }
}

struct HUDView: View {
    @ObservedObject var state: HUDState

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: state.extraDim ? "moon.fill" : (state.level < 0.5 ? "sun.min.fill" : "sun.max.fill"))
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 20)
                .contentTransition(.symbolEffect(.replace))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.15))
                    Capsule().fill(.primary)
                        .frame(width: max(6, geo.size.width * state.level))
                }
            }
            .frame(height: 6)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(GlassPill())
        .padding(2)
    }
}

struct GlassPill: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}
