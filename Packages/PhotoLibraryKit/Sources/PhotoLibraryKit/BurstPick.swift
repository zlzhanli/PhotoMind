import Foundation

/// Groups analyzable burst members by system `burstIdentifier`.
/// Only groups with 2+ local identifiers are returned; near-temporal non-burst photos never appear.
public func burstPickGroups(
    members: [(burstIdentifier: String, localIdentifier: String)]
) -> [[String]] {
    Dictionary(grouping: members.filter { !$0.burstIdentifier.isEmpty }, by: \.burstIdentifier)
        .values
        .map { $0.map(\.localIdentifier).sorted() }
        .filter { $0.count > 1 }
        .sorted { $0[0] < $1[0] }
}

/// Documents only replace the library lane. Screenshots stay in `.screenshots`.
public func effectiveCleanupLane(classified: CleanupLane, promoteToDocuments: Bool) -> CleanupLane {
    guard classified == .library, promoteToDocuments else { return classified }
    return .documents
}

/// Sticky merge so exact-hash scans do not wipe a documents lane set by visual analysis.
public func mergeCleanupLane(existing: String?, incoming: String) -> String {
    if existing == CleanupLane.documents.rawValue, incoming == CleanupLane.library.rawValue {
        return CleanupLane.documents.rawValue
    }
    return incoming
}
