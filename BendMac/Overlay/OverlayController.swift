import AppKit
import FoldCore
import MetalKit

final class OverlayWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor final class OverlayController {
    private(set) var window: OverlayWindow?
    private(set) var renderer: BendRenderer?
    private var view: MTKView?
    private var maximumDimension = 0
    var onFailure: (@MainActor (Error) -> Void)?
    var windowID: CGWindowID? { window.map { CGWindowID($0.windowNumber) } }

    func prepare(screen: NSScreen, frames: FrameStore, parameters: @escaping @MainActor () -> BendParameters)
        throws
    {
        hideAndRelease()
        let renderer = try BendRenderer(frames: frames, requiresLiveFrame: true)
        renderer.onError = onFailure
        renderer.parameters = parameters
        let window = OverlayWindow(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = renderer.makeView()
        view.layer?.isOpaque = false
        view.isPaused = true
        window.contentView = view
        window.setFrame(screen.frame, display: false)
        self.window = window
        self.renderer = renderer
        self.view = view
        maximumDimension = 0
        // Register a transparent, undrawn window with WindowServer for SCK's exclusion filter.
        window.orderFrontRegardless()
    }
    func show(fps: Int) {
        guard let window, let view else { return }
        if view.preferredFramesPerSecond != max(1, fps) { view.preferredFramesPerSecond = max(1, fps) }
        if view.isPaused { view.isPaused = false }
        if !window.isVisible { window.orderFrontRegardless() }
    }
    func applyBudget(_ budget: WorkBudget) {
        renderer?.blurQuality = budget.blurResolution
        guard let view else { return }
        if budget.renderFPS > 0 { view.preferredFramesPerSecond = budget.renderFPS }
        guard maximumDimension != budget.maximumDrawableDimension else { return }
        maximumDimension = budget.maximumDrawableDimension
        view.autoResizeDrawable = maximumDimension == 0
        if maximumDimension > 0 {
            let backing = view.convertToBacking(view.bounds).size
            let size = ResolutionBudget.size(
                width: Int(backing.width), height: Int(backing.height),
                maximum: maximumDimension)
            view.drawableSize = CGSize(width: size.x, height: size.y)
        } else {
            view.drawableSize = view.convertToBacking(view.bounds).size
        }
        renderer?.invalidateSurface()
    }
    func hideAndRelease() {
        window?.orderOut(nil)
        view?.isPaused = true
        view?.delegate = nil
        view?.releaseDrawables()
        window?.contentView = nil
        window = nil
        renderer = nil
        view = nil
    }
}
