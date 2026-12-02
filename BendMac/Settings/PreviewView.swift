import MetalKit
import SwiftUI

struct PreviewView: View {
    @ObservedObject var model: AppModel
    private var l: AppLanguage { model.language }
    var body: some View {
        StudioCard {
            VStack(spacing: 22) {
                HStack {
                    Label(l.text("Sample desktop", "Тестовый экран"), systemImage: "rectangle.on.rectangle")
                        .font(
                            .system(size: 10, weight: .semibold)
                        ).foregroundStyle(.secondary)
                    Spacer()
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !previewMoving)) { _ in
                        AngleReadout(angle: model.displayedPreviewAngle, size: 18).foregroundStyle(
                            StudioTheme.accent)
                    }
                }
                VStack(spacing: 0) {
                    MetalPreview(model: model).aspectRatio(16 / 10, contentMode: .fit).clipShape(
                        RoundedRectangle(cornerRadius: 12)
                    )
                    .padding(5).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.18))
                    )
                    .overlay(alignment: .top) {
                        RoundedRectangle(cornerRadius: 4).fill(.black).frame(width: 64, height: 13).offset(
                            y: 6)
                    }
                    RoundedRectangle(cornerRadius: 4).fill(
                        LinearGradient(
                            colors: [.gray, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                    ).frame(height: 10).padding(.horizontal, -18)
                }.frame(maxWidth: 520).padding(.horizontal, 26).padding(.vertical, 10).frame(
                    maxWidth: .infinity)
                HStack(spacing: 12) {
                    Button {
                        if model.previewPlaying { model.previewPlaying = false } else { model.playPreview() }
                    } label: {
                        Image(systemName: model.previewPlaying ? "pause.fill" : "play.fill").frame(
                            width: 28, height: 28)
                    }.buttonStyle(.borderless).accessibilityLabel(
                        l.text("Play preview", "Воспроизвести Preview"))
                    Text("0°").font(.system(size: 11)).foregroundStyle(.secondary)
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !previewMoving)) { _ in
                        Slider(
                            value: Binding(
                                get: { min(120, max(0, model.displayedPreviewAngle)) },
                                set: { model.previewAngle = $0 }),
                            in: 0...120
                        ).disabled(model.previewFollowsLid || model.previewPlaying)
                            .accessibilityLabel(l.text("Preview angle", "Угол Preview"))
                    }
                    Text("120°").font(.system(size: 11)).foregroundStyle(.secondary)
                    Toggle(l.text("Follow lid", "За крышкой"), isOn: $model.previewFollowsLid).toggleStyle(
                        .switch
                    ).controlSize(.small).font(.system(size: 11)).fixedSize()
                }
            }
        }
    }
    private var previewMoving: Bool {
        model.studioVisible && (model.previewPlaying || model.previewFollowsLid)
    }
}
struct MetalPreview: NSViewRepresentable {
    @ObservedObject var model: AppModel
    func makeCoordinator() -> Coordinator { Coordinator(model: model) }
    func makeNSView(context: Context) -> MTKView {
        let view = context.coordinator.renderer?.makeView() ?? MTKView()
        context.coordinator.view = view
        context.coordinator.updatePlayback(view, model: model)
        return view
    }
    func updateNSView(_ view: MTKView, context: Context) {
        view.setAccessibilityLabel(model.language.text("Effect preview", "Предпросмотр эффекта"))
        context.coordinator.updatePlayback(view, model: model)
        if context.coordinator.wasVisible != model.studioVisible {
            context.coordinator.wasVisible = model.studioVisible
            context.coordinator.renderer?.invalidateSurface()
            if !model.studioVisible { view.releaseDrawables() }
        }
        if model.studioVisible && view.isPaused { view.setNeedsDisplay(view.bounds) }
    }
    static func dismantleNSView(_ view: MTKView, coordinator: Coordinator) {
        view.isPaused = true
        coordinator.view = nil
        view.delegate = nil
        view.releaseDrawables()
    }
    @MainActor final class Coordinator {
        let renderer: BendRenderer?
        weak var view: MTKView?
        var wasVisible = false
        func updatePlayback(_ view: MTKView, model: AppModel) {
            let moving =
                model.studioVisible && (model.previewPlaying || model.previewFollowsLid)
                && model.workBudget.allowRender
            let fps = max(1, model.workBudget.renderFPS)
            if moving && view.preferredFramesPerSecond != fps { view.preferredFramesPerSecond = fps }
            if view.enableSetNeedsDisplay != !moving { view.enableSetNeedsDisplay = !moving }
            if view.isPaused != !moving { view.isPaused = !moving }
        }
        init(model: AppModel) {
            do { renderer = try BendRenderer(frames: model.previewFrames) } catch {
                renderer = nil
                Task { @MainActor [weak model] in
                    model?.status = "Preview is unavailable: \(error.localizedDescription)"
                }
            }
            renderer?.isVisible = { [weak model] in model?.studioVisible == true }
            renderer?.beforeDraw = { [weak model, weak self] in
                guard let model else { return }
                model.advancePreviewFrame()
                if let self, let view = self.view { self.updatePlayback(view, model: model) }
            }
            renderer?.parameters = { [weak model] in model?.parameters(preview: true) ?? BendParameters() }
        }
    }
}
