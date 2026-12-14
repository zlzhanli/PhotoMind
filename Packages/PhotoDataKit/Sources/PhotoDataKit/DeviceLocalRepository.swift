import Foundation
import SwiftData
import PhotoLibraryKit

public struct LocalVisionSignalSnapshot: Equatable, Sendable {
    public let eyesOpenScore: Double
    public let faceSharpnessScore: Double
    public let likelyEyesClosed: Bool

    public init(eyesOpenScore: Double, faceSharpnessScore: Double, likelyEyesClosed: Bool) {
        self.eyesOpenScore = eyesOpenScore
        self.faceSharpnessScore = faceSharpnessScore
        self.likelyEyesClosed = likelyEyesClosed
    }
}

@MainActor
public final class DeviceLocalRepository {
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    public func replaceVisionTieBreakSignals(_ signals: [UUID: FaceTieBreakSignal]) throws {
        for record in try context.fetch(FetchDescriptor<VisionTieBreakRecord>()) {
            context.delete(record)
        }
        for (assetID, signal) in signals {
            context.insert(VisionTieBreakRecord(
                assetID: assetID,
                eyesOpenScore: signal.eyesOpenScore,
                faceSharpnessScore: signal.faceSharpnessScore,
                likelyEyesClosed: signal.likelyEyesClosed,
                analysisVersion: 4
            ))
        }
        try context.save()
    }

    public func visionTieBreakSignals() throws -> [UUID: LocalVisionSignalSnapshot] {
        Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<VisionTieBreakRecord>()).map { record in
            (record.assetID, LocalVisionSignalSnapshot(
                eyesOpenScore: record.eyesOpenScore,
                faceSharpnessScore: record.faceSharpnessScore,
                likelyEyesClosed: record.likelyEyesClosed
            ))
        })
    }

    public func clearVisionTieBreakSignals() throws {
        for record in try context.fetch(FetchDescriptor<VisionTieBreakRecord>()) {
            context.delete(record)
        }
        try context.save()
    }

    public func clearAllLocalData() throws {
        let observations = try context.fetch(FetchDescriptor<FaceObservationRecord>())
        do {
            for record in observations { context.delete(record) }
            try clearVisionTieBreakSignals()
        } catch {
            context.rollback()
            throw error
        }
    }
}
