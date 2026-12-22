import SwiftUI
import AppKit

// The "Glass Cockpit" look: frosted floating panels, a glow that follows the cursor, scale-and-blur screen changes,
// and a composer that lifts when you reach for it. Everything here is skipped by the flat look (Settings ▸ Appearance).

/// Scale-and-blur used when the screen or the open session changes.
struct BlurScale: ViewModifier {
    var amount: Double      // 0 = settled, 1 = hidden
    func body(content: Content) -> some View {
        content.opacity(1 - amount).scaleEffect(1 - 0.025 * amount).blur(radius: 10 * amount)
    }
}

extension AnyTransition {
    /// Glass look: scale and blur. Flat look, or Reduce Motion: a plain fade.
    @MainActor static var cockpit: AnyTransition {
        AppSettings.shared.flatStyle ? .opacity : .modifier(active: BlurScale(amount: 1), identity: BlurScale(amount: 0))
    }
}

/// The session list and inspector float on frosted rounded panels, with a gutter around them.
struct FloatingPanel: ViewModifier {
    func body(content: Content) -> some View {
        if AppSettings.shared.flatStyle {
            content
        } else {
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            content.clipShape(shape).panel(shape).padding(10)
        }
    }
}

/// A soft green glow under the pointer.
struct CursorGlow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var point: CGPoint?

    var body: some View {
        GeometryReader { g in
            if let p = point, !reduceMotion {
                RadialGradient(colors: [HTB.green.opacity(0.10), .clear], center: UnitPoint(x: p.x / max(g.size.width, 1), y: p.y / max(g.size.height, 1)),
                               startRadius: 0, endRadius: 380)
            }
        }
        .animation(.easeOut(duration: 0.35), value: point)
        .background(MouseTracker { point = $0 })
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Reports the pointer position inside its own bounds, without taking any clicks.
struct MouseTracker: NSViewRepresentable {
    var onMove: (CGPoint) -> Void

    func makeNSView(context: Context) -> TrackerView { let v = TrackerView(); v.onMove = onMove; return v }
    func updateNSView(_ v: TrackerView, context: Context) { v.onMove = onMove }

    final class TrackerView: NSView {
        var onMove: ((CGPoint) -> Void)?
        private var monitor: Any?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] e in
                guard let self, e.window === self.window else { return e }
                let p = self.convert(e.locationInWindow, from: nil)
                if self.bounds.contains(p) { self.onMove?(p) }
                return e
            }
            window?.acceptsMouseMovedEvents = true
        }
        deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
    }
}

/// The prompt box rises a few points and glows when the pointer is over it.
struct ComposerLift: ViewModifier {
    @State private var hover = false
    func body(content: Content) -> some View {
        if AppSettings.shared.flatStyle {
            content
        } else {
            content
                .offset(y: hover ? -3 : 0).scaleEffect(hover ? 1.008 : 1)
                .shadow(color: HTB.green.opacity(hover ? 0.16 : 0), radius: 22, y: 8)
                .animation(.spring(response: 0.4, dampingFraction: 0.75), value: hover)
                .onHover { hover = $0 }
        }
    }
}
