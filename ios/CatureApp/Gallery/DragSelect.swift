import SwiftUI
import UIKit
import CatureCore

/// Drag a finger across the library to pick many photographs at once, as in Photos.
///
/// Sits behind the collage, exactly its size, so a touch's position in this view is its position on
/// the board. Two ways in:
/// - touch and hold a photograph, then drag without lifting: everything passed over is picked;
/// - while picking, swipe sideways from a photograph: picks, or unpicks if that one was already picked.
/// Dragging down a row picks everything between, in reading order. Near the top or bottom edge the
/// library scrolls by itself. Scrolling is paused while the finger is painting.
struct DragSelectSurface: UIViewRepresentable {
    /// Every tile on the board with its frame, in this view's coordinates.
    let tiles: [(id: UUID, frame: Masonry.Frame)]
    let picking: Bool
    @Binding var selection: Set<UUID>
    @Binding var painting: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.coordinator = context.coordinator
        context.coordinator.probe = view
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        let c = context.coordinator
        c.tiles = tiles
        c.picking = picking
        c.selection = selection
        c.setSelection = { selection = $0 }
        c.setPainting = { painting = $0 }
    }

    static func dismantleUIView(_ view: ProbeView, coordinator: Coordinator) {
        coordinator.detach()
    }

    /// Finds the scroll view it lives in, once it is on screen, and adds the gestures to it.
    final class ProbeView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { coordinator?.detach(); return }
            var v: UIView? = superview
            while let s = v, !(s is UIScrollView) { v = s.superview }
            if let scroll = v as? UIScrollView { coordinator?.attach(to: scroll) }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var tiles: [(id: UUID, frame: Masonry.Frame)] = []
        var picking = false
        var selection: Set<UUID> = []
        var setSelection: (Set<UUID>) -> Void = { _ in }
        var setPainting: (Bool) -> Void = { _ in }
        weak var probe: UIView?

        private weak var scroll: UIScrollView?
        private var hold: UILongPressGestureRecognizer?
        private var swipe: UIPanGestureRecognizer?
        private var paint: PaintSelection<UUID>?
        private weak var active: UIGestureRecognizer?
        private var link: CADisplayLink?
        private var lastShown: Set<UUID> = []

        /// How close to an edge the finger must be for the library to scroll, and how fast at the edge.
        private let edgeBand: CGFloat = 90
        private let edgeSpeed: CGFloat = 14

        func attach(to scrollView: UIScrollView) {
            guard scroll !== scrollView else { return }
            detach()
            scroll = scrollView
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(handle(_:)))
            // Just after the tile's own hold picks it, so the drag carries on from there.
            hold.minimumPressDuration = 0.4
            hold.delegate = self
            let swipe = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
            swipe.maximumNumberOfTouches = 1
            swipe.delegate = self
            scrollView.addGestureRecognizer(hold)
            scrollView.addGestureRecognizer(swipe)
            // A sideways swipe while picking wins over scrolling; anything else fails at once and scrolls.
            scrollView.panGestureRecognizer.require(toFail: swipe)
            self.hold = hold
            self.swipe = swipe
        }

        func detach() {
            stopAutoScroll()
            if let hold { hold.view?.removeGestureRecognizer(hold) }
            if let swipe { swipe.view?.removeGestureRecognizer(swipe) }
            hold = nil; swipe = nil; scroll = nil
        }

        // MARK: Deciding when to paint

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let probe, tileID(at: g.location(in: probe)) != nil else { return false }
            if g === swipe, let pan = swipe {
                // Sideways only, and only once something is picked: vertical drags still scroll.
                guard picking else { return false }
                let v = pan.velocity(in: probe)
                return abs(v.x) > abs(v.y) * 1.2
            }
            return true
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // The tile's own tap and hold, and the library's swipe to close, keep working alongside.
            other !== scroll?.panGestureRecognizer
        }

        // MARK: Painting

        @objc private func handle(_ g: UIGestureRecognizer) {
            guard let probe else { return }
            let p = g.location(in: probe)
            switch g.state {
            case .began:
                guard paint == nil, let id = tileID(at: p) else { return }
                let mode: PaintSelection<UUID>.Mode? = g === hold ? .pick : nil
                guard let start = PaintSelection(tiles: tiles, anchor: id, selection: selection, mode: mode) else { return }
                paint = start
                active = g
                // Stop the scroll view from following this finger.
                if let scroll {
                    scroll.panGestureRecognizer.isEnabled = false
                    scroll.panGestureRecognizer.isEnabled = true
                    scroll.isScrollEnabled = false
                }
                setPainting(true)
                show(start.selection, haptic: true)
                startAutoScroll()
            case .changed:
                guard active === g else { return }
                update(at: p)
            case .ended, .cancelled, .failed:
                guard active === g else { return }
                finish()
            default:
                break
            }
        }

        private func update(at p: CGPoint) {
            guard var current = paint else { return }
            if current.move(to: Double(p.x), Double(p.y)) {
                paint = current
                show(current.selection, haptic: true)
            }
        }

        private func show(_ next: Set<UUID>, haptic: Bool) {
            guard next != lastShown else { return }
            lastShown = next
            if haptic { Haptics.tick() }
            setSelection(next)
        }

        private func finish() {
            paint = nil
            active = nil
            lastShown = []
            stopAutoScroll()
            scroll?.isScrollEnabled = true
            setPainting(false)
        }

        private func tileID(at p: CGPoint) -> UUID? {
            tiles.first { $0.frame.contains(Double(p.x), Double(p.y)) }?.id
        }

        // MARK: Scrolling at the edges

        private func startAutoScroll() {
            guard link == nil else { return }
            let l = CADisplayLink(target: self, selector: #selector(tick))
            l.add(to: .main, forMode: .common)
            link = l
        }

        private func stopAutoScroll() {
            link?.invalidate()
            link = nil
        }

        @objc private func tick() {
            guard let scroll, let g = active, let probe, paint != nil else { return }
            let inset = scroll.adjustedContentInset
            let y = g.location(in: scroll).y - scroll.contentOffset.y
            let top = inset.top + edgeBand, bottom = scroll.bounds.height - inset.bottom - edgeBand
            var dy: CGFloat = 0
            if y < top { dy = -edgeSpeed * min(1, (top - y) / edgeBand) }
            else if y > bottom { dy = edgeSpeed * min(1, (y - bottom) / edgeBand) }
            guard dy != 0 else { return }
            let minY = -inset.top
            let maxY = max(minY, scroll.contentSize.height - scroll.bounds.height + inset.bottom)
            let next = min(max(scroll.contentOffset.y + dy, minY), maxY)
            guard next != scroll.contentOffset.y else { return }
            scroll.contentOffset.y = next
            // The board moved under a still finger: pick up whatever it is over now.
            update(at: g.location(in: probe))
        }
    }
}
