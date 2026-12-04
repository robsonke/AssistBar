import AppKit
import SwiftUI

/// Small floating pill at the top of the screen while the mic is open. Click-through, never takes focus.
@MainActor
final class HUD {
    static let shared = HUD()
    private lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 150, height: 40),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = NSHostingView(rootView: HUDView())
        return p
    }()

    func show(_ on: Bool) {
        guard on else { return panel.orderOut(nil) }
        if let s = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: s.frame.midX - 75, y: s.visibleFrame.maxY - 48))
        }
        panel.orderFrontRegardless()
    }
}

private struct HUDView: View {
    private let weights: [CGFloat] = [0.6, 1, 0.8, 1, 0.6]  // bar i moves this much with the mic level

    private func barHeight(_ i: Int) -> CGFloat { 4 + CGFloat(model.level) * 18 * weights[i] }

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(.red).frame(width: 9, height: 9)
            Text("Listening").font(.system(size: 13, weight: .medium))
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    Capsule().fill(.red).frame(width: 3, height: barHeight(i))
                }
            }
            .frame(height: 22)
            .animation(.easeOut(duration: 0.1), value: model.level)
        }
        .padding(.horizontal, 14)
        .frame(width: 150, height: 40)
        .background(.regularMaterial, in: Capsule())
    }
}
