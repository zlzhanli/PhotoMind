import Photos

extension PhotoAccessState {
    public init(status: PHAuthorizationStatus) {
        switch status {
        case .notDetermined:
            self = .notDetermined
        case .restricted:
            self = .restricted
        case .denied:
            self = .denied
        case .authorized:
            self = .authorized
        case .limited:
            self = .limited
        @unknown default:
            self = .restricted
        }
    }
}

extension MediaFacts {
    /// - Parameter checksRawResource: `PHAssetResource` lookup is expensive and often hits the main queue.
    ///   Pass `false` for bulk scans that only need media type / subtypes.
    public init(asset: PHAsset, checksRawResource: Bool = true) {
        let mediaType: MediaType
        switch asset.mediaType {
        case .image:
            mediaType = .image
        case .video:
            mediaType = .video
        case .audio:
            mediaType = .audio
        case .unknown:
            mediaType = .unknown
        @unknown default:
            mediaType = .unknown
        }

        var traits = Traits()
        let subtypes = asset.mediaSubtypes
        if subtypes.contains(.photoLive) || asset.playbackStyle == .livePhoto {
            traits.insert(.livePhoto)
        }
        if subtypes.contains(.photoScreenshot) {
            traits.insert(.screenshot)
        }
        if subtypes.contains(.photoAnimation) {
            traits.insert(.animation)
        }
        if subtypes.contains(.photoPanorama) {
            traits.insert(.panorama)
        }
        if subtypes.contains(.photoDepthEffect) {
            traits.insert(.depthEffect)
        }
        if subtypes.contains(.spatialMedia) {
            traits.insert(.spatial)
        }
        if subtypes.contains(.photoHDR) {
            traits.insert(.hdr)
        }

        self.init(
            mediaType: mediaType,
            traits: traits,
            isBurst: isBurstPhoto(representsBurst: asset.representsBurst, burstIdentifier: asset.burstIdentifier),
            hasRawResource: checksRawResource ? Self.assetHasRawResource(asset) : false
        )
    }

    private static func assetHasRawResource(_ asset: PHAsset) -> Bool {
        return PHAssetResource.assetResources(for: asset).contains { resource in
            let identifier = resource.uniformTypeIdentifier.lowercased()
            return identifier.contains("raw") || identifier.contains("dng")
        }
    }
}
