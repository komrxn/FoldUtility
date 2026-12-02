import FoldCore
import SwiftUI

struct EffectStudio: View {
    @ObservedObject var model: AppModel
    private var l: AppLanguage { model.language }
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(l.text("Shape the fold", "Настройте сгиб")).font(
                        .system(size: 28, weight: .semibold)
                    ).tracking(-0.7)
                    Text(
                        l.text("Try it here. Then move your lid.", "Проверьте здесь. Затем двигайте крышку.")
                    ).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 14) {
                    VStack(alignment: .trailing, spacing: 5) {
                        HStack(spacing: 6) {
                            Circle().fill(model.sensorStatus == .connected ? StudioTheme.accent : .orange)
                                .frame(width: 5, height: 5)
                            Text(sensorLabel).font(.system(size: 11, weight: .medium))
                        }
                        Text(l.text("Live lid angle", "Угол крышки сейчас")).font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    AngleReadout(angle: model.sensorAngle)
                }.padding(.horizontal, 18).padding(.vertical, 12).background(
                    StudioTheme.panel, in: RoundedRectangle(cornerRadius: 12))
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 22) {
                    previewColumn.frame(minWidth: 420, maxWidth: .infinity)
                    tuningColumn.frame(width: 450)
                }
                VStack(spacing: 22) {
                    previewColumn
                    tuningColumn
                }
            }
            StudioCard {
                HStack(alignment: .top, spacing: 32) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(
                            l.text("Hold while still", "Удерживать при остановке"), isOn: $model.holdEffect)
                        Text(
                            l.text(
                                "Off saves energy after motion stops.",
                                "Выключено: экономия энергии после остановки.")
                        ).font(.system(size: 11)).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 14) {
                        Toggle(l.text("Opening sound", "Звук при открывании"), isOn: $model.sound)
                        Toggle(
                            l.text("Launch at login", "Запускать при входе"),
                            isOn: Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
                    }.frame(width: 250, alignment: .leading)
                }.font(.system(size: 12))
            }
            Label(
                model.statusText,
                systemImage: model.phase == .needsAttention ? "exclamationmark.circle" : "info.circle"
            )
            .font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(
                horizontal: false, vertical: true)
        }
    }
    private var sensorLabel: String {
        switch model.sensorStatus {
        case .connected: l.text("Sensor connected", "Датчик подключён")
        case .missing: l.text("Sensor not found", "Датчик не найден")
        case .denied: l.text("Sensor access denied", "Нет доступа к датчику")
        case .readError: l.text("Sensor read error", "Ошибка датчика")
        }
    }
    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(l.text("Preview", "Предпросмотр")).font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(l.text("Preview uses a sample image", "Preview использует тестовый экран")).font(
                    .system(size: 11)
                )
                .foregroundStyle(.secondary)
            }
            PreviewView(model: model)
            HStack(spacing: 8) {
                Image(systemName: "command").font(.system(size: 11))
                Text(l.text("⌘⇧Esc pauses the desktop effect", "⌘⇧Esc отключает эффект экрана")).font(
                    .system(size: 11))
            }.foregroundStyle(.secondary)
        }
    }
    private var tuningColumn: some View {
        VStack(spacing: 14) {
            HStack {
                Text(l.text("Effect", "Эффект")).font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(l.text("Reset", "Сбросить")) { model.resetDraft() }.buttonStyle(.borderless).font(
                    .system(size: 11))
            }
            StudioCard {
                VStack(alignment: .leading, spacing: 14) {
                    Picker(l.text("Style", "Стиль"), selection: $model.selectedStyle) {
                        ForEach(EffectStyle.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }.pickerStyle(.segmented)
                    if model.selectedStyle != model.appliedStyle
                        || model.draftTuning.sanitized() != model.appliedTuning
                    {
                        Label(
                            l.text(
                                "Preview changes · Apply effect to save",
                                "Изменения в Preview · нажмите «Применить эффект»"),
                            systemImage: "circle.dotted"
                        ).font(.system(size: 11)).foregroundStyle(StudioTheme.accent)
                    }
                    row(
                        l.text("Perspective", "Перспектива"),
                        detail: l.text("Viewing distance", "Расстояние до зрителя"), key: \.perspective)
                    row(
                        l.text("Extra depth", "Добавить глубину"),
                        detail: l.text("0% holds the plane still", "0% — неподвижная плоскость"),
                        key: \.stretch)
                    Divider()
                    row(l.text("Blur", "Размытие"), detail: l.text("Soft focus", "Мягкий фокус"), key: \.blur)
                    row(
                        l.text("Blur starts", "Начало размытия"),
                        detail: l.text("Sharp area near hinge", "Чёткая зона у шарнира"), key: \.blurStarts)
                    row(
                        l.text("Blur spread", "Ширина перехода"),
                        detail: l.text("Softness of the edge", "Плавность границы"), key: \.blurSpread)
                    row(
                        l.text("Shadow", "Тень"), detail: l.text("Fold shading", "Затемнение сгиба"),
                        key: \.shadow)
                    Divider()
                    row(
                        l.text("Starting angle", "Начальный угол"),
                        detail: l.text("Begin below this angle", "Начинать ниже этого угла"),
                        key: \.workingAngle, degrees: true)
                    Button(l.text("Use current lid angle", "Взять текущий угол крышки")) {
                        model.useCurrentAngle()
                    }.buttonStyle(.borderless).font(.system(size: 11))
                }
            }
        }
    }
    private func row(
        _ title: String, detail: String, key: WritableKeyPath<Tuning, Double>, degrees: Bool = false
    ) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(
                    degrees
                        ? "\(Int(model.draftTuning[keyPath: key]))°"
                        : "\(Int(model.draftTuning[keyPath: key] * 100))%"
                )
                .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(
                    StudioTheme.accent
                ).frame(width: 42, alignment: .trailing)
            }
            HStack(spacing: 12) {
                Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).frame(
                    width: 145, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { model.draftTuning[keyPath: key] },
                        set: { model.draftTuning[keyPath: key] = $0 }), in: degrees ? 40...120 : 0...1
                ).accessibilityLabel(title).controlSize(.small)
            }
        }
    }
}
