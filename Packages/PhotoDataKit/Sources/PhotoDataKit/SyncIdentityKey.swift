import Foundation

public enum SyncIdentityKey {
    public static func recordKey(for evidence: IdentityEvidence) -> String? {
        if let cloudIdentifier = evidence.cloudIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !cloudIdentifier.isEmpty {
            return "cloud:\(cloudIdentifier)"
        }
        guard let fingerprint = evidence.contentFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines),
              !fingerprint.isEmpty,
              evidence.pixelWidth > 0,
              evidence.pixelHeight > 0 else { return nil }
        return "fp:\(fingerprint):\(evidence.pixelWidth)x\(evidence.pixelHeight)"
    }

    public static func tagKey(name: String) -> String {
        "tag:\(name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased())"
    }
}

extension IdentityEvidence {
    var syncCloudIdentifier: String { cloudIdentifier ?? "" }
    var syncFingerprint: String { contentFingerprint ?? "" }
}
