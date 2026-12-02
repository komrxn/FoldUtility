import FoldCore
import SwiftUI

struct CompatibilityView: View {
    @ObservedObject var model: AppModel
    private var l: AppLanguage { model.language }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(l.text("Compatibility", "Совместимость")).font(.system(size: 24, weight: .semibold))
            StudioCard {
                VStack(alignment: .leading, spacing: 14) {
                    Label(
                        model.compatibility.automaticAvailable
                            ? l.text("Sensor read successful on this Mac", "Датчик читается на этом Mac")
                            : l.text("Manual Preview is available", "Ручной Preview доступен"),
                        systemImage: model.compatibility.automaticAvailable
                            ? "checkmark.circle.fill" : "info.circle"
                    ).foregroundStyle(model.compatibility.automaticAvailable ? .green : StudioTheme.accent)
                    Text(model.modelIdentifier).font(.system(.body, design: .monospaced))
                    Text(ProcessInfo.processInfo.operatingSystemVersionString).font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text(
                        l.text(
                            "A successful read enables the effect. It does not mark a model as fully tested.",
                            "Успешное чтение разрешает эффект, но не означает, что модель полностью протестирована."
                        )
                    ).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            Text(
                l.text(
                    "Expected: MacBook Pro 14/16″ from M1 Pro/Max; MacBook Air from M2. M1 Air and 13″ Touch Bar models usually have no readable angle sensor.",
                    "Ожидается поддержка MacBook Pro 14/16″ от M1 Pro/Max и MacBook Air от M2. У M1 Air и 13″ моделей с Touch Bar доступного датчика обычно нет."
                )
            ).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            if let catalog = model.compatibilityCatalog {
                Text(l.text("Evidence updated: ", "Данные обновлены: ") + catalog.updated).font(
                    .system(size: 11)
                ).foregroundStyle(.secondary)
                ForEach(catalog.entries, id: \.name) { entry in
                    StudioCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(entry.name).font(.system(size: 14, weight: .semibold))
                                Spacer()
                                Text(
                                    entry.category == .expected
                                        ? l.text("Expected", "Ожидается")
                                        : l.text("Usually unavailable", "Обычно недоступен")
                                ).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Text(entry.identifiers.joined(separator: ", ")).font(
                                .system(size: 10, design: .monospaced)
                            ).foregroundStyle(.secondary)
                            Text(l == .russian ? (entry.evidenceRussian ?? entry.evidence) : entry.evidence)
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(
                                entry.testedOS.map { l.text("Tested: ", "Проверено: ") + $0 }
                                    ?? l.text(
                                        "No full device QA recorded", "Полная проверка устройства не записана"
                                    )
                            ).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Text(
                l.text(
                    "New models are not blocked by a whitelist. Availability depends on a real HID read. Screen Recording and an active built-in display are also required.",
                    "Новые модели не блокируются списком. Доступность определяется реальным чтением HID. Также нужны разрешение записи экрана и активный встроенный дисплей."
                )
            ).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}
