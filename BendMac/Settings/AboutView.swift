import AppKit
import SwiftUI

struct AboutView: View {
    @ObservedObject var model: AppModel
    private var l: AppLanguage { model.language }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("FoldUtility").font(.system(size: 32, weight: .bold))
            Text(
                l.text(
                    "A native fold effect. Version \(AppInfo.version).",
                    "Нативный эффект сгиба. Версия \(AppInfo.version).")
            ).foregroundStyle(.secondary)
            StudioCard {
                VStack(alignment: .leading, spacing: 12) {
                    Label(l.text("Privacy", "Приватность"), systemImage: "lock.shield").font(.headline)
                    Text(
                        l.text(
                            "Video frames are processed in memory on your Mac and cleared when the effect stops. No audio, screen files, analytics, activation service or mandatory network requests. Preview uses a synthetic image.",
                            "Видеокадры обрабатываются в памяти Mac и очищаются при остановке эффекта. Нет записи звука, файлов экрана, аналитики, активации и обязательных сетевых запросов. Preview использует искусственное изображение."
                        )
                    ).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    if let url = AppInfo.privacyURL {
                        Link(l.text("Privacy policy", "Политика конфиденциальности"), destination: url)
                    }
                }
            }
            StudioCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(l.text("Compatibility", "Совместимость")).font(.headline)
                    Text(
                        l.text(
                            "The automatic effect requires a MacBook with a readable lid-angle sensor and Screen Recording permission. Manual Preview works without either. Protected video and HDR content may appear differently.",
                            "Автоматический эффект требует MacBook с доступным датчиком угла крышки и разрешение записи экрана. Ручной Preview работает без них. Защищённое видео и HDR могут отображаться иначе."
                        )
                    ).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                }
            }
            StudioCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(l.text("Support info", "Данные для поддержки")).font(.headline)
                    Text(
                        l.text(
                            "Includes model, OS and sensor status. No serial number or screen content.",
                            "Модель, ОС и статус датчика. Без серийного номера и содержимого экрана.")
                    ).font(.system(size: 12)).foregroundStyle(.secondary)
                    Button(l.text("Copy support info", "Копировать данные")) {
                        let text =
                            "FoldUtility \(AppInfo.version)\n\(model.modelIdentifier)\n\(ProcessInfo.processInfo.operatingSystemVersionString)\nSensor: \(model.sensorStatus)\nPhase: \(model.phase)"
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                    if let url = AppInfo.supportURL {
                        Link(l.text("Support", "Поддержка"), destination: url)
                    }
                }
            }
            Text(
                l.text(
                    "Includes components adapted from the MIT-licensed BendMac project.",
                    "Включает компоненты проекта BendMac, адаптированные по лицензии MIT."
                )
            ).font(.system(size: 12)).foregroundStyle(.secondary)
            DisclosureGroup(l.text("Open source license", "Лицензия открытого кода")) {
                Text(licenseText).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
            }
        }
    }
    private var licenseText: String {
        guard let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
            let text = try? String(contentsOf: url, encoding: .utf8)
        else { return l.text("License resource unavailable.", "Файл лицензии недоступен.") }
        return text
    }
}
