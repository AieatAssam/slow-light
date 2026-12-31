import MetalKit
import SwiftUI

struct LiveView: UIViewRepresentable {
    let attach: @MainActor (MTKView) -> Void

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.backgroundColor = .black
        attach(view)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {}
}
