import MetalKit
import SwiftUI

struct LiveView: UIViewRepresentable {
    let attach: @MainActor (MTKView) -> Void
    /// A finger rests on the picture at this place, in 0...1 of its width and height.
    let onHold: @MainActor (CGPoint) -> Void

    func makeCoordinator() -> Holder { Holder(onHold: onHold) }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.backgroundColor = .black
        // SwiftUI's own long press does not say where.
        view.addGestureRecognizer(
            UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Holder.hold)))
        attach(view)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) { context.coordinator.onHold = onHold }

    @MainActor final class Holder: NSObject {
        var onHold: @MainActor (CGPoint) -> Void

        init(onHold: @escaping @MainActor (CGPoint) -> Void) { self.onHold = onHold }

        @objc func hold(_ press: UILongPressGestureRecognizer) {
            guard press.state == .began, let view = press.view else { return }
            let point = press.location(in: view)
            onHold(CGPoint(x: point.x / view.bounds.width, y: point.y / view.bounds.height))
        }
    }
}
