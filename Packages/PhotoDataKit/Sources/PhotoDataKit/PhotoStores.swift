import Foundation
import SwiftData
import SwiftUI

public enum PhotoStores {
    public static func makeMetadataContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(Self.metadataModels)
        let configuration = ModelConfiguration(
            "PhotoMindMetadata",
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    public static func makeDeviceLocalContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(Self.deviceLocalModels)
        let configuration = ModelConfiguration(
            "PhotoMindDeviceLocal",
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    static let metadataModels: [any PersistentModel.Type] = [
        PhotoAssetRecord.self,
        SuggestionRecord.self,
        DecisionRecord.self,
        PhotoIdentityRecord.self,
        DuplicateGroupRecord.self,
        DuplicateMembershipRecord.self,
        TagRecord.self,
        TagAssignmentRecord.self,
        ScanTaskRecord.self,
    ]

    static let deviceLocalModels: [any PersistentModel.Type] = [
        FaceObservationRecord.self,
        VisionTieBreakRecord.self,
    ]
}

public struct AppStores {
    public let metadata: ModelContainer
    public let deviceLocal: ModelContainer

    public init() throws {
        metadata = try PhotoStores.makeMetadataContainer()
        deviceLocal = try PhotoStores.makeDeviceLocalContainer()
    }
}

private struct DeviceLocalContainerKey: EnvironmentKey {
    static let defaultValue: ModelContainer? = nil
}

extension EnvironmentValues {
    public var deviceLocalContainer: ModelContainer? {
        get { self[DeviceLocalContainerKey.self] }
        set { self[DeviceLocalContainerKey.self] = newValue }
    }
}
