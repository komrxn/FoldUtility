import FoldCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var l: AppLanguage { model.language }
    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Rectangle().fill(StudioTheme.line).frame(height: 1)
            ScrollView {
                Group {
                    switch page {
                    case 1: CompatibilityView(model: model)
                    case 2: AboutView(model: model)
                    default: EffectStudio(model: model)
                    }
                }.padding(26).frame(maxWidth: 1400, alignment: .topLeading).frame(maxWidth: .infinity)
            }
            footer
        }
        .background(StudioTheme.background)
        .preferredColorScheme(.dark)
        .tint(StudioTheme.accent)
        .environment(\.locale, l.locale)
        .onExitCommand { model.disable() }
        .onChange(of: page) { _, value in
            if value != 0 {
                model.previewPlaying = false
                model.previewFollowsLid = false
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: page)
    }
    private var toolbar: some View {
        HStack(spacing: 16) {
            Image("BrandMark").resizable().frame(width: 42, height: 42).clipShape(
                RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 3) {
                Text("FoldUtility").font(.system(size: 18, weight: .semibold)).tracking(-0.4)
                Text(l.text("A desktop in motion", "Экран в движении")).font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 16)
            Picker(l.text("Workspace", "Раздел"), selection: $page) {
                Text(l.text("Studio", "Студия")).tag(0)
                Text(l.text("Your Mac", "Ваш Mac")).tag(1)
                Text(l.text("About", "О программе")).tag(2)
            }.pickerStyle(.segmented).frame(width: 330)
            Spacer(minLength: 16)
            Picker(l.text("Language", "Язык"), selection: $model.language) {
                ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
            }.labelsHidden().frame(width: 100).accessibilityLabel(l.text("Language", "Язык"))
        }.padding(.horizontal, 28).padding(.top, 38).padding(.bottom, 18).background(StudioTheme.toolbar)
    }
    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(StudioTheme.line).frame(height: 1)
            HStack(spacing: 16) {
                Image(systemName: "internaldrive").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(l.text("Only on this Mac", "Только на этом Mac")).font(
                        .system(size: 12, weight: .medium))
                    Text(l.text("No recordings. No uploads.", "Без сохранения и отправки кадров.")).font(
                        .system(size: 11)
                    ).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                if model.wantsEnabled {
                    Button(l.text("Pause", "Пауза")) { model.disable() }.buttonStyle(.bordered)
                        .keyboardShortcut(.escape, modifiers: [.command, .shift])
                }
                Button {
                    Task { await model.applyDraft() }
                } label: {
                    Label(l.text("Apply effect", "Применить эффект"), systemImage: "checkmark").font(
                        .system(size: 13, weight: .semibold)
                    ).padding(.horizontal, 12).padding(.vertical, 6)
                }.buttonStyle(.borderedProminent).controlSize(.large)
            }.padding(.horizontal, 28).padding(.vertical, 18)
        }.background(StudioTheme.toolbar)
    }
}

enum StudioTheme {
    static let accent = Color(red: 0.30, green: 0.61, blue: 0.94)
    static let background = Color(red: 0.064, green: 0.076, blue: 0.096)
    static let toolbar = Color(red: 0.081, green: 0.093, blue: 0.113)
    static let sidebar = toolbar
    static let panel = Color(red: 0.092, green: 0.108, blue: 0.135)
    static let line = Color.white.opacity(0.075)
}
struct StudioCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        content.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(
            StudioTheme.panel, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Reserves all three digits and the degree sign, so 99 → 100 never relayouts the panel.
struct AngleReadout: View {
    let angle: Double?
    var size: CGFloat = 36
    var body: some View {
        Text(angle.map { "\(Int($0))°" } ?? "—")
            .font(.system(size: size, weight: .light, design: .rounded)).monospacedDigit()
            .lineLimit(1).frame(width: size * 3.1, alignment: .trailing)
            .accessibilityLabel(angle.map { "\(Int($0))°" } ?? "—")
    }
}
