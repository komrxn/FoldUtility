import Darwin
import FoldCore
import Foundation

enum CompatibilityCategory: String, Codable {
    case expected, usuallyUnavailable, unknown
}

struct CompatibilityEntry: Decodable {
    let name: String
    let identifiers: [String]
    let category: CompatibilityCategory
    let evidence: String
    let evidenceRussian: String?
    let testedOS: String?
}

struct CompatibilityAssessment {
    let category: CompatibilityCategory
    let automaticAvailable: Bool
    let evidence: String
    let testedOS: String?
}

struct CompatibilityCatalog: Decodable {
    let updated: String
    let entries: [CompatibilityEntry]

    static func bundled() throws -> CompatibilityCatalog {
        guard let url = Bundle.main.url(forResource: "Compatibility", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let data = try Data(contentsOf: url)
        guard data.count <= 64 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let catalogue = try JSONDecoder().decode(Self.self, from: data)
        guard catalogue.entries.count <= 100, !catalogue.updated.isEmpty,
            catalogue.entries.allSatisfy({
                !$0.name.isEmpty && !$0.evidence.isEmpty && $0.identifiers.count <= 100
            })
        else { throw CocoaError(.fileReadCorruptFile) }
        return catalogue
    }

    func assessment(modelIdentifier: String, runtime: SensorStatus) -> CompatibilityAssessment {
        let entry = entries.first { $0.identifiers.contains(modelIdentifier) }
        return CompatibilityAssessment(
            category: entry?.category ?? .unknown,
            automaticAvailable: runtime == .connected,
            evidence: entry?.evidence
                ?? "Unknown model: availability is determined by the actual sensor read.",
            testedOS: entry?.testedOS
        )
    }
}

enum SystemModel {
    static var identifier: String {
        var count = 0
        guard sysctlbyname("hw.model", nil, &count, nil, 0) == 0, count > 0, count < 256 else {
            return "Unknown Mac"
        }
        var bytes = [CChar](repeating: 0, count: count)
        guard sysctlbyname("hw.model", &bytes, &count, nil, 0) == 0 else { return "Unknown Mac" }
        return String(cString: bytes)
    }
}
