import Foundation
import SwiftData
import SwiftUI

public enum PhotoStores {
    /// 个人开发账号不支持 iCloud。付费 Apple Developer Team 配好容器后改为 `true`，并恢复 entitlements / Signing iCloud。
    public static let isCloudKitSyncEnabled = false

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

    public static func makeSyncContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(Self.syncModels)
        let useCloudKit = isCloudKitSyncEnabled && !inMemory
        let configuration = ModelConfiguration(
            "PhotoMindSync",
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: useCloudKit ? .private("iCloud.com.photomind") : .none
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

    static let syncModels: [any PersistentModel.Type] = [
        SyncedDecisionRecord.self, SyncedTagRecord.self, SyncedTagAssignmentRecord.self,
        SyncedGroupReviewRecord.self, SyncedIdentitySkipRecord.self,
    ]
}

public struct AppStores {
    public let metadata: ModelContainer
    public let deviceLocal: ModelContainer
    public let sync: ModelContainer
    public let syncAvailabilityMessage: String?

    public init() throws {
        metadata = try PhotoStores.makeMetadataContainer()
        deviceLocal = try PhotoStores.makeDeviceLocalContainer()
        guard PhotoStores.isCloudKitSyncEnabled else {
            sync = try PhotoStores.makeSyncContainer()
            syncAvailabilityMessage = "跨设备同步暂未启用（个人开发账号不支持 iCloud）"
            return
        }
        do {
            sync = try PhotoStores.makeSyncContainer()
            syncAvailabilityMessage = nil
        } catch {
            sync = try PhotoStores.makeSyncContainer(inMemory: true)
            syncAvailabilityMessage = "跨设备同步不可用：\(error.localizedDescription)"
        }
    }
}

private struct DeviceLocalContainerKey: EnvironmentKey {
    static let defaultValue: ModelContainer? = nil
}

private struct SyncContainerKey: EnvironmentKey {
    static let defaultValue: ModelContainer? = nil
}

private struct SyncAvailabilityMessageKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    public var deviceLocalContainer: ModelContainer? {
        get { self[DeviceLocalContainerKey.self] }
        set { self[DeviceLocalContainerKey.self] = newValue }
    }

    public var syncContainer: ModelContainer? {
        get { self[SyncContainerKey.self] }
        set { self[SyncContainerKey.self] = newValue }
    }

    public var syncAvailabilityMessage: String? {
        get { self[SyncAvailabilityMessageKey.self] }
        set { self[SyncAvailabilityMessageKey.self] = newValue }
    }
}
