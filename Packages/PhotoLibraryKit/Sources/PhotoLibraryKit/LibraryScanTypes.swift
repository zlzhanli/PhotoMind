import Foundation

#if canImport(UIKit)
import UIKit
public typealias LibraryPlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
public typealias LibraryPlatformImage = NSImage
#endif

public struct ExactDuplicateGroupSnapshot: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let assetIdentifiers: [String]

    public init(id: UUID, assetIdentifiers: [String]) {
        self.id = id
        self.assetIdentifiers = assetIdentifiers
    }
}

public struct ExactDuplicateScanResult: Sendable {
    public let groups: [ExactDuplicateGroupSnapshot]
    public let processedCount: Int
    public let deferredCount: Int

    public init(groups: [ExactDuplicateGroupSnapshot], processedCount: Int, deferredCount: Int) {
        self.groups = groups
        self.processedCount = processedCount
        self.deferredCount = deferredCount
    }
}
