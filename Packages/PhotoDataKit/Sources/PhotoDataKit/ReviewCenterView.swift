import AVKit
import Foundation
import Photos
import PhotoLibraryKit
import SwiftData
import SwiftUI
#if canImport(UIKit)
import PhotosUI
#endif

@MainActor
public struct ReviewCenterView: View {
    @StateObject private var model: ReviewCenterModel
    private let onScan: (@MainActor () async throws -> ExactDuplicateScanResult)?
    private let onVisualAnalysis: (@MainActor () async throws -> VisualAnalysisResult)?
    @Environment(\.deviceLocalContainer) private var deviceLocalContainer
    @Environment(\.syncContainer) private var syncContainer
    @Environment(\.syncAvailabilityMessage) private var syncAvailabilityMessage
    @State private var isShowingFolderSources = false
#if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
#endif

    public init(
        context: ModelContext,
        onScan: (@MainActor () async throws -> ExactDuplicateScanResult)? = nil,
        onVisualAnalysis: (@MainActor () async throws -> VisualAnalysisResult)? = nil
    ) {
        _model = StateObject(wrappedValue: ReviewCenterModel(context: context))
        self.onScan = onScan
        self.onVisualAnalysis = onVisualAnalysis
    }

    public var body: some View {
        let compact: Bool
#if os(iOS)
        compact = horizontalSizeClass == .compact
#else
        compact = false
#endif
        return FilmReviewHome(model: model, isCompact: compact, onScan: onScan, onVisualAnalysis: onVisualAnalysis, onFolderImport: { isShowingFolderSources = true })
            .task {
                model.configureScans(exact: onScan, visual: onVisualAnalysis)
                model.useDeviceLocalContainer(deviceLocalContainer)
                model.useSyncContainer(syncContainer, unavailableMessage: syncAvailabilityMessage)
                model.load()
            }
            .sheet(isPresented: $model.isShowingSettings) {
                ReviewSettingsView(model: model)
            }
            .sheet(item: $model.selectedGroup) { group in
                ReviewGroupDetailView(group: group, onDecision: model.setDecision)
            }
#if os(macOS)
            .sheet(isPresented: $isShowingFolderSources) {
                FolderSourcesView(context: model.folderMetadataContext)
            }
#endif
    }
}

private struct FilmReviewHome: View {
    @ObservedObject var model: ReviewCenterModel
    let isCompact: Bool
    let onScan: (@MainActor () async throws -> ExactDuplicateScanResult)?
    let onVisualAnalysis: (@MainActor () async throws -> VisualAnalysisResult)?
    let onFolderImport: () -> Void
    @State private var destination: ReviewDestination = .film
    @State private var isLibrarySelecting = false
    @State private var librarySelection = Set<String>()
    @State private var isShowingLibraryDeletionConfirmation = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("PhotoMind")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                if destination != .library {
#if os(macOS)
                    Button(action: onFolderImport) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 16, weight: .medium))
                            .frame(width: 38, height: 38)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mac 文件夹导入")
#endif
                    Button { model.isShowingSettings = true } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 16, weight: .medium))
                            .frame(width: 38, height: 38)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("标签与设置")
                }
            }
            .padding(.horizontal, isCompact ? 18 : 24)
            .padding(.top, 8)
            .padding(.bottom, 4)

            if model.isScanRunning {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(model.scanProgressText.isEmpty ? "正在后台扫描…" : model.scanProgressText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(ReviewPalette.paperShade)
            } else if !model.statusMessage.isEmpty {
                Text(model.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 6)
                    .lineLimit(2)
            }

            Group {
                if model.accessState == .authorized || model.accessState == .limited {
                    switch destination {
                    case .film:
                        filmContent
                    case .confirmation:
                        ReviewConfirmationPage(model: model)
                    case .library:
                        ReviewLibraryPage(model: model, isSelecting: $isLibrarySelecting, selection: $librarySelection)
                    }
                } else {
                    ReviewPhotoAccessPage(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .bottom) {
            ReviewDock(
                destination: $destination,
                selectedCount: model.selectedIdentifiers.count,
                actionTitle: dockActionTitle,
                isActionDisabled: dockActionDisabled,
                secondaryActionTitle: {
                    guard destination == .film else { return "" }
                    switch model.filmQueueMode {
                    case .captureQuality: return "暂不处理"
                    case .documents: return "加入待删除"
                    case .groups: return ""
                    }
                }(),
                secondaryAction: performSecondaryDockAction,
                isLibrarySelecting: isLibrarySelecting,
                librarySelectionCount: librarySelection.count,
                libraryDeleteAction: { isShowingLibraryDeletionConfirmation = true },
                libraryAddAction: addLibrarySelectionToConfirmation,
                action: performDockAction
            )
            .frame(maxWidth: .infinity)
            .padding(.bottom, 8)
        }
        .confirmationDialog(
            "将所选项目移到照片 App 的最近删除？",
            isPresented: $isShowingLibraryDeletionConfirmation,
            titleVisibility: .visible
        ) {
            Button("删除 \(librarySelection.count) 项", role: .destructive) {
                let identifiers = Array(librarySelection)
                Task {
                    let succeeded = await model.deleteFromLibrary(localIdentifiers: identifiers)
                    if succeeded {
                        librarySelection.removeAll()
                        isLibrarySelecting = false
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            let protectedCount = model.librarySelectionProtectionCount(librarySelection)
            Text(protectedCount > 0
                 ? "所选项目将在照片 App 的最近删除中保留 30 天后自动删除。其中 \(protectedCount) 项已收藏或加入你的相册。"
                 : "所选项目将在照片 App 的最近删除中保留 30 天后自动删除。")
        }
        .onChange(of: destination) { _, newValue in
            if newValue != .library {
                isLibrarySelecting = false
                librarySelection.removeAll()
            }
        }
        .background(ReviewPalette.paper.ignoresSafeArea())
        .preferredColorScheme(.light)
    }

    @ViewBuilder
    private var filmContent: some View {
        VStack(spacing: 0) {
            if hasScanResults {
                scanSummaryBar
            }
            if isCompact {
                CompactFilmPage(
                    model: model,
                    onScan: onScan,
                    onVisualAnalysis: onVisualAnalysis,
                    onOpenLibrary: { destination = .library }
                )
            } else {
                RegularFilmPage(model: model)
            }
        }
    }

    private var hasScanResults: Bool {
        model.scanSummary.duplicateGroupCount > 0
            || model.scanSummary.similarGroupCount > 0
            || model.scanSummary.burstPickGroupCount > 0
            || model.scanSummary.captureQualityCount > 0
            || model.scanSummary.documentCount > 0
    }

    private var scanSummaryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    model.focusFirstGroup(isDuplicate: true)
                } label: {
                    Text("\(model.scanSummary.duplicateGroupCount) 组完全重复")
                }
                .disabled(model.scanSummary.duplicateGroupCount == 0)
                Text("·")
                Button {
                    model.focusFirstGroup(isDuplicate: false)
                } label: {
                    Text("\(model.scanSummary.similarGroupCount) 组相似")
                }
                .disabled(model.scanSummary.similarGroupCount == 0)
                if model.scanSummary.burstPickGroupCount > 0 {
                    Text("·")
                    Button {
                        model.focusFirstBurstPickGroup()
                    } label: {
                        Text("\(model.scanSummary.burstPickGroupCount) 组连拍")
                    }
                }
                Text("·")
                Button {
                    model.setFilmQueueMode(.captureQuality)
                } label: {
                    Text("\(model.scanSummary.captureQualityCount) 张拍摄质量待看")
                }
                .disabled(model.scanSummary.captureQualityCount == 0)
                Text("·")
                Button {
                    model.setFilmQueueMode(.documents)
                } label: {
                    Text("\(model.scanSummary.documentCount) 张文档待整理")
                }
                .disabled(model.scanSummary.documentCount == 0)
            }
            .font(.system(size: 12, weight: .medium))
            .buttonStyle(.plain)
            .foregroundStyle(ReviewPalette.ink)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
        }
        .background(.white.opacity(0.45))
        .clipped()
    }

    private var activeFilmGroup: ReviewGroupSnapshot? {
        model.groups.first(where: { $0.id == model.activeGroupID }) ?? model.groups.first
    }

    private var focusedFilmAsset: ReviewAssetSnapshot? {
        if model.filmQueueMode == .captureQuality {
            return model.captureQualityQueue.first(where: { $0.localIdentifier == model.focusedAssetID }) ?? model.captureQualityQueue.first
        }
        if model.filmQueueMode == .documents {
            return model.documentQueue.first(where: { $0.localIdentifier == model.focusedAssetID }) ?? model.documentQueue.first
        }
        guard let group = activeFilmGroup else { return nil }
        if let focused = model.focusedAssetID,
           let asset = group.assets.first(where: { $0.localIdentifier == focused }) {
            return asset
        }
        return group.assets.first(where: { $0.localIdentifier == group.keeperID }) ?? group.assets.first
    }

    private var dockActionTitle: String {
        switch destination {
        case .film:
            guard let asset = focusedFilmAsset else { return "" }
            if model.filmQueueMode == .captureQuality { return model.filmDockTitle(forCaptureQuality: asset) }
            if model.filmQueueMode == .documents { return "忽略文档" }
            guard let group = activeFilmGroup else { return "" }
            return model.filmDockTitle(for: asset, in: group)
        case .confirmation:
            guard model.isConfirmationPendingPane else { return "" }
            return model.isDeleting ? "正在删除…" : "确认删除"
        case .library:
            return ""
        }
    }

    private var dockActionDisabled: Bool {
        switch destination {
        case .film:
            guard let asset = focusedFilmAsset else { return true }
            if model.filmQueueMode != .groups { return asset.isHidden || model.isDeleting }
            guard let group = activeFilmGroup else { return true }
            return model.isFilmDockDisabled(for: asset, in: group)
        case .confirmation:
            return !model.isConfirmationPendingPane || model.selectedIdentifiers.isEmpty || model.isDeleting
        case .library:
            return true
        }
    }

    private func performDockAction() {
        switch destination {
        case .film:
            guard let asset = focusedFilmAsset else { return }
            if model.filmQueueMode == .captureQuality {
                model.performCaptureQualityDockAction(for: asset)
            } else if model.filmQueueMode == .documents {
                model.setDecision(.ignore, for: asset)
            } else if let group = activeFilmGroup {
                _ = model.performFilmDockAction(for: asset, in: group)
            }
        case .confirmation:
            Task { await model.confirmDeletion() }
        case .library:
            break
        }
    }

    private func performSecondaryDockAction() {
        guard let asset = focusedFilmAsset else { return }
        if model.filmQueueMode == .captureQuality { model.ignoreCaptureQualityAsset(asset) }
        if model.filmQueueMode == .documents { model.addCaptureQualityToConfirmation([asset.localIdentifier]) }
    }

    private func addLibrarySelectionToConfirmation() {
        model.addLibrarySelectionToConfirmation(librarySelection)
        librarySelection.removeAll()
        isLibrarySelecting = false
    }
}

@MainActor
private final class ReviewCenterModel: ObservableObject {
    @Published private(set) var snapshot = ReviewLibrarySnapshot(assets: [], tags: [])
    @Published private(set) var manualVideos: [PHAsset] = []
    @Published private(set) var libraryPhotos: [PHAsset] = []
    @Published var selectedIdentifiers: Set<String> = []
    @Published var filmQueueMode: FilmQueueMode = .groups
    @Published var activeGroupID: UUID?
    @Published var focusedAssetID: String?
    @Published var isLoading = false
    @Published var isDeleting = false
    @Published var isShowingDeletionSheet = false
    @Published var isShowingSettings = false
    @Published var selectedGroup: ReviewGroupSnapshot?
    @Published var statusMessage = ""
    @Published var isScanRunning = false
    @Published var scanProgressText = ""
    @Published var isConfirmationPendingPane = true
    @Published private(set) var accessState = PhotoAccessState(status: PHPhotoLibrary.authorizationStatus(for: .readWrite))

    private var repository: MetadataRepository
    private let metadataContext: ModelContext
    private var deviceLocalRepository: DeviceLocalRepository?
    private var syncContainer: ModelContainer?
    private var syncReconciler: SyncReconciler?
    @Published private(set) var pendingConfirmations: [IdentityConfirmationItem] = []
    @Published private(set) var syncAvailabilityMessage: String?
    private var photoAlbumMembers = Set<String>()
    private var keeperByGroupID: [UUID: String] = [:]
    private var confirmationGroupIDs: [String: UUID] = [:]
    private var scanTask: Task<Void, Never>?
    private var exactScanWork: (@MainActor () async throws -> ExactDuplicateScanResult)?
    private var visualAnalysisWork: (@MainActor () async throws -> VisualAnalysisResult)?

    init(context: ModelContext) {
        metadataContext = context
        repository = MetadataRepository(context: context)
    }

    var folderMetadataContext: ModelContext { metadataContext }

    func useSyncContainer(_ container: ModelContainer?, unavailableMessage: String? = nil) {
        syncAvailabilityMessage = unavailableMessage
        guard syncContainer !== container else { return }
        syncContainer = container
        if let container {
            let syncContext = ModelContext(container)
            repository = MetadataRepository(context: metadataContext, syncContext: syncContext)
            syncReconciler = SyncReconciler(syncContext: syncContext, metadataContext: metadataContext)
        }
    }

    func useDeviceLocalContainer(_ container: ModelContainer?) {
        deviceLocalRepository = container.map { DeviceLocalRepository(context: ModelContext($0)) }
    }

    func configureScans(
        exact: (@MainActor () async throws -> ExactDuplicateScanResult)?,
        visual: (@MainActor () async throws -> VisualAnalysisResult)?
    ) {
        exactScanWork = exact
        visualAnalysisWork = visual
    }

    func startConfiguredFullLibraryScan(includeCaptureQuality: Bool = true) {
        startFullLibraryScan(
            exact: exactScanWork,
            visual: visualAnalysisWork,
            includeCaptureQuality: includeCaptureQuality
        )
    }

    var groups: [ReviewGroupSnapshot] {
        let allAssetsByID = Dictionary(uniqueKeysWithValues: snapshot.assets.map { ($0.id, $0) })
        let groupIDs = Set(snapshot.assets.flatMap { $0.suggestions.compactMap(\.groupID) })
        return groupIDs.compactMap { groupID in
            let members = snapshot.assets.filter { asset in asset.suggestions.contains { $0.groupID == groupID } }
            let activeMembers = members.filter { $0.decision != .ignore && $0.decision != .deleted && $0.decision != .deleteCandidate }
            let candidates = activeMembers.map { reviewCandidate(for: $0) }
            let explicitKeeper = activeMembers.first(where: { $0.decision == .favorite })
                ?? activeMembers.first(where: { $0.decision == .keep })
            let plan = planGroupReview(
                candidates,
                preferredKeeperID: keeperByGroupID[groupID] ?? explicitKeeper?.localIdentifier
            )
            let keeperID = plan?.keeperID
            let sortedMembers = members.sorted { $0.localIdentifier < $1.localIdentifier }
            let groupKind = sortedMembers.first?.suggestions.first(where: { $0.groupID == groupID })?.kindRaw
            let groupTitle: String
            switch groupKind {
            case SuggestionKind.exactDuplicate.rawValue: groupTitle = "完全重复"
            case SuggestionKind.burstPick.rawValue: groupTitle = "连拍优选"
            default: groupTitle = "相似照片"
            }
            var deletableIDs = Set(plan?.deleteSuggestionIDs ?? [])
            if keeperID != nil {
                deletableIDs.formUnion(members.filter {
                    $0.decision == .deleteCandidate && protections(for: $0).isEmpty
                }.map(\.localIdentifier))
            }
            return ReviewGroupSnapshot(
                id: groupID,
                title: groupTitle + " · \(members.count) 张",
                assets: sortedMembers,
                keeperID: keeperID,
                keeperLabel: keeperID.flatMap { id in
                    allAssetsByID.values.first(where: { $0.localIdentifier == id })
                }?.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? "一张照片",
                reason: members.compactMap { asset in
                    asset.suggestions.first(where: { $0.groupID == groupID })?.reason
                }.first ?? groupTitle,
                suggestedDeletes: deletableIDs
            )
        }.sorted { $0.title < $1.title }
    }

    var favoriteAssets: [ReviewAssetSnapshot] {
        snapshot.assets.filter { $0.decision == .favorite }
    }

    var captureQualityQueue: [ReviewAssetSnapshot] {
        makeCaptureQualityQueue(
            assets: snapshot.assets,
            availableIdentifiers: Set(libraryPhotos.map(\.localIdentifier))
        )
    }

    var documentQueue: [ReviewAssetSnapshot] {
        snapshot.assets.filter { asset in
            asset.cleanupLane == CleanupLane.documents.rawValue
                && asset.decision != .ignore
                && asset.decision != .deleted
                && asset.suggestions.contains { $0.kindRaw == SuggestionKind.documentOrganization.rawValue }
        }.sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
    }

    var scanSummary: ScanSummary {
        ScanSummary(
            groupTitles: groups.map(\.title),
            captureQualityCount: captureQualityQueue.count,
            documentCount: documentQueue.count
        )
    }

    func assets(for tag: ReviewTagSnapshot) -> [ReviewAssetSnapshot] {
        snapshot.assets.filter { $0.tags.contains(tag.name) }
    }

    func load() {
        isLoading = true
        defer { isLoading = false }
        accessState = PhotoAccessState(status: PHPhotoLibrary.authorizationStatus(for: .readWrite))
        do {
            if let syncReconciler {
                let result = try syncReconciler.reconcile()
                pendingConfirmations = result.pendingConfirmations
            }
            let storedSnapshot = try repository.reviewSnapshot()
            let localVisionSignals = try deviceLocalRepository?.visionTieBreakSignals() ?? [:]
            let photoAssets = PHAsset.fetchAssets(withLocalIdentifiers: storedSnapshot.assets.map(\.localIdentifier), options: nil)
            var albumMembers = Set<String>()
            var visibleIdentifiers = Set<String>()
            var liveAssets: [String: PHAsset] = [:]
            photoAssets.enumerateObjects { asset, _, _ in
                visibleIdentifiers.insert(asset.localIdentifier)
                liveAssets[asset.localIdentifier] = asset
                if assetBelongsToUserCreatedAlbum(asset) {
                    albumMembers.insert(asset.localIdentifier)
                }
            }
            photoAlbumMembers = albumMembers
            let hydratedAssets = storedSnapshot.assets.compactMap { asset -> ReviewAssetSnapshot? in
                guard let live = liveAssets[asset.localIdentifier] else { return nil }
                let signal = localVisionSignals[asset.id]
                return ReviewAssetSnapshot(
                    id: asset.id,
                    localIdentifier: asset.localIdentifier,
                    creationDate: asset.creationDate,
                    pixelWidth: asset.pixelWidth,
                    pixelHeight: asset.pixelHeight,
                    mediaKind: asset.mediaKind,
                    cleanupLane: asset.cleanupLane,
                    isSystemFavorite: live.isFavorite,
                    isHidden: live.isHidden,
                    hasUserAdjustments: live.hasAdjustments,
                    sharpnessScore: asset.sharpnessScore,
                    qualityScore: asset.qualityScore,
                    aestheticsScore: asset.aestheticsScore,
                    blockSharpnessScore: asset.blockSharpnessScore,
                    darkClippingShare: asset.darkClippingShare,
                    brightClippingShare: asset.brightClippingShare,
                    contrastScore: asset.contrastScore,
                    eyesOpenScore: signal?.eyesOpenScore,
                    faceSharpnessScore: signal?.faceSharpnessScore,
                    likelyEyesClosed: signal?.likelyEyesClosed,
                    pairedVideoBytes: asset.pairedVideoBytes,
                    decision: asset.decision,
                    suggestions: asset.suggestions,
                    tags: asset.tags
                )
            }
            snapshot = ReviewLibrarySnapshot(
                assets: hydratedAssets,
                tags: storedSnapshot.tags
            )
            let videos = PHAsset.fetchAssets(with: .video, options: nil)
            var foundVideos: [PHAsset] = []
            videos.enumerateObjects { asset, _, _ in foundVideos.append(asset) }
            manualVideos = foundVideos
            let photos = PHAsset.fetchAssets(with: .image, options: nil)
            var foundPhotos: [PHAsset] = []
            photos.enumerateObjects { asset, _, _ in foundPhotos.append(asset) }
            libraryPhotos = foundPhotos
            if activeGroupID == nil || !groups.contains(where: { $0.id == activeGroupID }) {
                activeGroupID = groups.first?.id
            }
            switch filmQueueMode {
            case .groups:
                if let activeGroup = groups.first(where: { $0.id == activeGroupID }),
                   !activeGroup.assets.contains(where: { $0.localIdentifier == focusedAssetID }) {
                    focusedAssetID = activeGroup.keeperID
                }
            case .captureQuality:
                if !captureQualityQueue.contains(where: { $0.localIdentifier == focusedAssetID }) {
                    focusedAssetID = captureQualityQueue.first?.localIdentifier
                }
            case .documents:
                if !documentQueue.contains(where: { $0.localIdentifier == focusedAssetID }) {
                    focusedAssetID = documentQueue.first?.localIdentifier
                }
            }
            let visibleIDs = Set(snapshot.assets.map(\.localIdentifier))
                .union(libraryPhotos.map(\.localIdentifier))
                .union(manualVideos.map(\.localIdentifier))
            selectedIdentifiers.formIntersection(visibleIDs)
            pruneProtectedSelections()
            confirmationGroupIDs = confirmationGroupIDs.filter { selectedIdentifiers.contains($0.key) }
            keeperByGroupID = Dictionary(uniqueKeysWithValues: keeperByGroupID.filter { entry in
                groups.contains(where: { $0.id == entry.key && $0.assets.contains(where: { $0.localIdentifier == entry.value }) })
            })
        } catch {
            statusMessage = "读取审核信息失败：\(error.localizedDescription)"
        }
    }

    func requestPhotoAccess() {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
            Task { @MainActor in
                self?.accessState = PhotoAccessState(status: status)
                self?.load()
            }
        }
    }

    func protectionReasons(for asset: ReviewAssetSnapshot) -> [String] {
        protections(for: asset).reasons
    }

    func toggleSelection(for asset: ReviewAssetSnapshot) {
        // Hidden stays out; album/favorite protection only blocks *automatic* suggestions.
        if asset.isHidden { return }
        confirmationGroupIDs[asset.localIdentifier] = nil
        toggle(asset.localIdentifier)
    }

    func toggleManualVideo(_ asset: PHAsset, selected: Bool) {
        if selected { selectedIdentifiers.insert(asset.localIdentifier) }
        else { selectedIdentifiers.remove(asset.localIdentifier) }
    }

    func toggleLibrarySelection(localIdentifier: String) {
        if selectedIdentifiers.contains(localIdentifier) {
            selectedIdentifiers.remove(localIdentifier)
        } else {
            selectedIdentifiers.insert(localIdentifier)
        }
    }

    func chooseKeeper(_ asset: ReviewAssetSnapshot, in group: ReviewGroupSnapshot) {
        do {
            try repository.setDecision(localIdentifier: asset.localIdentifier, intent: .keep)
            try repository.recordGroupReview(memberLocalIdentifiers: group.assets.map(\.localIdentifier), keeperLocalIdentifier: asset.localIdentifier)
            keeperByGroupID[group.id] = asset.localIdentifier
            focusedAssetID = asset.localIdentifier
            selectedIdentifiers.remove(asset.localIdentifier)
            activeGroupID = group.id
            load()
        } catch {
            statusMessage = "保留决定未能保存：\(error.localizedDescription)"
        }
    }

    func addGroupToConfirmation(_ group: ReviewGroupSnapshot) -> Bool {
        guard !group.suggestedDeletes.isEmpty else { return false }
        let keeperID = group.keeperID
        if let keeperID,
           let keeper = group.assets.first(where: { $0.localIdentifier == keeperID }),
           keeper.decision != .keep,
           keeper.decision != .favorite {
            do {
                try repository.setDecision(localIdentifier: keeper.localIdentifier, intent: .keep)
                try repository.recordGroupReview(
                    memberLocalIdentifiers: group.assets.map(\.localIdentifier),
                    keeperLocalIdentifier: keeper.localIdentifier
                )
                keeperByGroupID[group.id] = keeper.localIdentifier
                selectedIdentifiers.remove(keeper.localIdentifier)
                load()
            } catch {
                statusMessage = "保存保留决定失败：\(error.localizedDescription)"
                return false
            }
        }
        for identifier in group.suggestedDeletes {
            confirmationGroupIDs[identifier] = group.id
        }
        selectedIdentifiers.formUnion(group.suggestedDeletes)
        statusMessage = "已保留本组推荐照片，\(group.suggestedDeletes.count) 项可删除照片已加入确认。"
        return true
    }

    func addCaptureQualityToConfirmation(_ identifiers: [String]) {
        let assetsByIdentifier = Dictionary(uniqueKeysWithValues: snapshot.assets.map { ($0.localIdentifier, $0) })
        var added = 0
        var skipped = 0
        for identifier in Set(identifiers) {
            guard let asset = assetsByIdentifier[identifier],
                  asset.suggestions.contains(where: {
                      $0.kindRaw == SuggestionKind.captureQuality.rawValue
                          || $0.kindRaw == SuggestionKind.documentOrganization.rawValue
                  }) else {
                skipped += 1
                continue
            }
            guard protections(for: asset).isEmpty,
                  asset.decision != .ignore,
                  asset.decision != .deleted else {
                skipped += 1
                continue
            }
            selectedIdentifiers.insert(identifier)
            confirmationGroupIDs[identifier] = nil
            added += 1
        }
        statusMessage = skipped == 0
            ? "已将 \(added) 张加入删除确认，请逐张检查后统一确认。"
            : "已加入 \(added) 张，另有 \(skipped) 张受保护或已不可用，未加入。"
    }

    enum FilmDockResult {
        case none
        case kept
        case movedToConfirmation
        case removedFromConfirmation
    }

    func filmDockTitle(for asset: ReviewAssetSnapshot, in group: ReviewGroupSnapshot) -> String {
        if asset.isHidden { return "隐藏照片不可删除" }
        if asset.localIdentifier == group.keeperID
            || asset.decision == .keep
            || asset.decision == .favorite {
            if asset.decision == .keep || asset.decision == .favorite {
                return "已留下"
            }
            return "留下"
        }
        if selectedIdentifiers.contains(asset.localIdentifier) {
            return "移出待删除"
        }
        return "加入待删除"
    }

    func filmDockTitle(forCaptureQuality asset: ReviewAssetSnapshot) -> String {
        selectedIdentifiers.contains(asset.localIdentifier) ? "移出待删除" : "加入待删除"
    }

    func performCaptureQualityDockAction(for asset: ReviewAssetSnapshot) {
        guard !asset.isHidden else { return }
        if selectedIdentifiers.contains(asset.localIdentifier) {
            selectedIdentifiers.remove(asset.localIdentifier)
            confirmationGroupIDs[asset.localIdentifier] = nil
            statusMessage = "已从待删除清单移除。"
        } else {
            selectedIdentifiers.insert(asset.localIdentifier)
            confirmationGroupIDs[asset.localIdentifier] = nil
            statusMessage = "已加入待删除，可在确认页查看原因后再删除。"
        }
    }

    func ignoreCaptureQualityAsset(_ asset: ReviewAssetSnapshot) {
        let queue = captureQualityQueue
        let currentIndex = queue.firstIndex(where: { $0.localIdentifier == asset.localIdentifier }) ?? -1
        do {
            try repository.setDecision(localIdentifier: asset.localIdentifier, intent: .ignore)
            load()
            let updatedQueue = captureQualityQueue
            guard !updatedQueue.isEmpty else {
                focusedAssetID = nil
                statusMessage = "已暂不处理这张。拍摄质量队列已完成。"
                return
            }
            focusedAssetID = updatedQueue[min(max(currentIndex, 0), updatedQueue.count - 1)].localIdentifier
            statusMessage = "已暂不处理这张。"
        } catch {
            statusMessage = "暂不处理未能保存：\(error.localizedDescription)"
        }
    }

    func focusCaptureQualityAsset(_ asset: ReviewAssetSnapshot) {
        filmQueueMode = .captureQuality
        focusedAssetID = asset.localIdentifier
    }

    func setFilmQueueMode(_ mode: FilmQueueMode) {
        filmQueueMode = mode
        if mode == .groups {
            activeGroupID = groups.first(where: { $0.id == activeGroupID })?.id ?? groups.first?.id
            if let group = groups.first(where: { $0.id == activeGroupID }) {
                focusedAssetID = group.keeperID ?? group.assets.first?.localIdentifier
            }
        } else if mode == .captureQuality {
            focusedAssetID = captureQualityQueue.first?.localIdentifier
        } else {
            focusedAssetID = documentQueue.first?.localIdentifier
        }
    }

    func focusFirstGroup(isDuplicate: Bool) {
        setFilmQueueMode(.groups)
        let prefix = isDuplicate ? "完全重复" : "相似照片"
        guard let group = groups.first(where: { $0.title.hasPrefix(prefix) }) else { return }
        activeGroupID = group.id
        focusedAssetID = group.keeperID ?? group.assets.first?.localIdentifier
    }

    func focusFirstBurstPickGroup() {
        setFilmQueueMode(.groups)
        guard let group = groups.first(where: { $0.title.hasPrefix("连拍优选") }) else { return }
        activeGroupID = group.id
        focusedAssetID = group.keeperID ?? group.assets.first?.localIdentifier
    }

    func advanceCaptureQuality(by delta: Int) {
        guard !captureQualityQueue.isEmpty else { return }
        let currentIndex = captureQualityQueue.firstIndex(where: { $0.localIdentifier == focusedAssetID }) ?? 0
        let nextIndex = (currentIndex + delta + captureQualityQueue.count) % captureQualityQueue.count
        focusedAssetID = captureQualityQueue[nextIndex].localIdentifier
    }

    func isFilmDockDisabled(for asset: ReviewAssetSnapshot, in group: ReviewGroupSnapshot) -> Bool {
        if asset.isHidden { return true }
        if asset.decision == .keep || asset.decision == .favorite {
            return asset.localIdentifier == group.keeperID || !selectedIdentifiers.contains(asset.localIdentifier)
        }
        return false
    }

    @discardableResult
    func performFilmDockAction(for asset: ReviewAssetSnapshot, in group: ReviewGroupSnapshot) -> FilmDockResult {
        if asset.isHidden { return .none }
        if asset.localIdentifier == group.keeperID
            || asset.decision == .keep
            || asset.decision == .favorite {
            if asset.decision == .keep || asset.decision == .favorite {
                return .none
            }
            chooseKeeper(asset, in: group)
            statusMessage = "已标记留下这张。可点其他照片加入待删除。"
            return .kept
        }
        if selectedIdentifiers.contains(asset.localIdentifier) {
            selectedIdentifiers.remove(asset.localIdentifier)
            confirmationGroupIDs[asset.localIdentifier] = nil
            statusMessage = "已从待删除清单移除。"
            return .removedFromConfirmation
        }
        confirmationGroupIDs[asset.localIdentifier] = group.id
        selectedIdentifiers.insert(asset.localIdentifier)
        if asset.localIdentifier != group.keeperID,
           let keeperID = group.keeperID,
           let keeper = group.assets.first(where: { $0.localIdentifier == keeperID }),
           keeper.decision != .keep,
           keeper.decision != .favorite {
            do {
                try repository.setDecision(localIdentifier: keeper.localIdentifier, intent: .keep)
                keeperByGroupID[group.id] = keeper.localIdentifier
                selectedIdentifiers.remove(keeper.localIdentifier)
                load()
            } catch {
                statusMessage = "保存保留决定失败：\(error.localizedDescription)"
            }
        }
        statusMessage = "已加入待删除。可在确认页查看原因后再删。"
        return .movedToConfirmation
    }

    func startExactDuplicateScan(_ work: @escaping @MainActor () async throws -> ExactDuplicateScanResult) {
        enqueueScan(progress: "正在扫描精确重复…图库较大时可能要几分钟") {
            let result = try await work()
            self.statusMessage = "精确重复：处理 \(result.processedCount) 项，组 \(result.groups.count) 个。"
        }
    }

    func startVisualAnalysisScan(_ work: @escaping @MainActor () async throws -> VisualAnalysisResult) {
        enqueueScan(progress: "正在分析相似与质量…图库较大时可能要几分钟") {
            let result = try await work()
            let visionStatus = result.visionWasCollapsed
                ? "Vision 特征在当前环境不可用，已跳过语义复核。"
                : "语义复核 \(result.visionRefinedPairCount) 对。"
            self.statusMessage = "相似与质量：分析 \(result.analyzedCount) 项，组 \(result.groupCount) 个。\(visionStatus)"
        }
    }

    var captureQualityReasons: [String: [String]] {
        var reasons: [String: [String]] = [:]
        for asset in snapshot.assets {
            let findings = asset.suggestions.filter { $0.kindRaw == SuggestionKind.captureQuality.rawValue }
            if !findings.isEmpty { reasons[asset.localIdentifier] = findings.map(\.reason).sorted() }
        }
        return reasons
    }

    func startCaptureQualityScan() {
        enqueueScan(progress: "正在检查拍摄质量…") {
            self.statusMessage = try await CaptureQualityIndexer(repository: self.repository).run { checked, total in
                self.scanProgressText = "正在检查拍摄质量 · \(checked) / \(total)"
            }
            self.filmQueueMode = .captureQuality
        }
    }

    func startFullLibraryScan(
        exact: (@MainActor () async throws -> ExactDuplicateScanResult)?,
        visual: (@MainActor () async throws -> VisualAnalysisResult)?,
        includeCaptureQuality: Bool = true
    ) {
        guard exact != nil || visual != nil || includeCaptureQuality else { return }
        enqueueScan(progress: "正在本地扫描…图库较大时可能要几分钟") {
            if let exact {
                self.scanProgressText = "正在扫描精确重复…"
                let result = try await exact()
                self.statusMessage = "精确重复：处理 \(result.processedCount) 项，组 \(result.groups.count) 个。"
            }
            if let visual {
                self.scanProgressText = "正在分析相似与质量…可能需要几分钟"
                let result = try await visual()
                let visionStatus = result.visionWasCollapsed
                    ? "Vision 特征在当前环境不可用，已跳过语义复核。"
                    : "语义复核 \(result.visionRefinedPairCount) 对。"
                self.statusMessage = "相似与质量：分析 \(result.analyzedCount) 项，组 \(result.groupCount) 个。\(visionStatus)"
            }
            if includeCaptureQuality {
                self.scanProgressText = "正在检查拍摄质量…"
                self.statusMessage = try await CaptureQualityIndexer(repository: self.repository).run { checked, total in
                    self.scanProgressText = "正在检查拍摄质量 · \(checked) / \(total)"
                }
            }
            self.load()
            let summary = self.scanSummary
            self.statusMessage = "扫描完成：\(summary.duplicateGroupCount) 组完全重复、\(summary.similarGroupCount) 组相似、\(summary.burstPickGroupCount) 组连拍、\(summary.captureQualityCount) 张拍摄质量、\(summary.documentCount) 张文档待整理。"
        }
    }

    private func enqueueScan(progress: String, work: @escaping @MainActor () async throws -> Void) {
        guard !isScanRunning else {
            statusMessage = "已有扫描在进行，请稍候。"
            return
        }
        scanTask?.cancel()
        isScanRunning = true
        scanProgressText = progress
        statusMessage = progress
        scanTask = Task { @MainActor in
            defer {
                self.isScanRunning = false
                self.scanProgressText = ""
                self.load()
            }
            do {
                try await work()
            } catch is CancellationError {
                self.statusMessage = "扫描已取消。"
            } catch {
                self.statusMessage = "扫描失败：\(error.localizedDescription)"
            }
        }
    }

    func deleteFromLibrary(localIdentifiers: [String]) async -> Bool {
        guard !localIdentifiers.isEmpty else { return true }
        guard !isDeleting else {
            statusMessage = "正在删除，请稍候。"
            return false
        }
        isDeleting = true
        defer { isDeleting = false }
        let identifiers = Array(Set(localIdentifiers))
        let records = identifiers.map(deletionRecordInput(for:))
        do {
            let deleted = try await PhotoLibraryDeletion.delete(localIdentifiers: identifiers)
            selectedIdentifiers.subtract(deleted)
            do {
                try repository.recordSuccessfulDeletions(records.filter { deleted.contains($0.localIdentifier) })
            } catch {
                load()
                statusMessage = "照片已删除，但删除记录保存失败：\(error.localizedDescription)"
                return true
            }
            load()
            statusMessage = deleted.isEmpty ? "所选项目已不在当前图库。" : "已将 \(deleted.count) 项移到照片 App 最近删除。"
            return true
        } catch {
            statusMessage = "删除失败：\(error.localizedDescription)"
            return false
        }
    }

    func deleteFromLibrary(localIdentifier: String) async {
        _ = await deleteFromLibrary(localIdentifiers: [localIdentifier])
    }

    func addLibrarySelectionToConfirmation(_ identifiers: Set<String>) {
        let visibleAssets = PHAsset.fetchAssets(withLocalIdentifiers: Array(identifiers), options: nil)
        visibleAssets.enumerateObjects { [self] asset, _, _ in
            guard !asset.isHidden else { return }
            self.selectedIdentifiers.insert(asset.localIdentifier)
            self.confirmationGroupIDs[asset.localIdentifier] = nil
        }
        statusMessage = "已将所选项目加入确认清单，可在确认页统一删除。"
    }

    func librarySelectionProtectionCount(_ identifiers: Set<String>) -> Int {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(identifiers), options: nil)
        var count = 0
        assets.enumerateObjects { asset, _, _ in
            if asset.isFavorite || assetBelongsToUserCreatedAlbum(asset) {
                count += 1
            }
        }
        return count
    }

    private func deletionRecordInput(for identifier: String) -> DeletionRecordInput {
        let video = manualVideos.first { $0.localIdentifier == identifier }
        let photo = snapshot.assets.first { $0.localIdentifier == identifier }
        let libraryAsset = libraryPhotos.first { $0.localIdentifier == identifier }
        return DeletionRecordInput(
            localIdentifier: identifier,
            mediaKind: video == nil ? (photo?.mediaKind ?? "still") : "video",
            pixelWidth: video?.pixelWidth ?? photo?.pixelWidth ?? libraryAsset?.pixelWidth ?? 0,
            pixelHeight: video?.pixelHeight ?? photo?.pixelHeight ?? libraryAsset?.pixelHeight ?? 0,
            creationDate: video?.creationDate ?? photo?.creationDate ?? libraryAsset?.creationDate
        )
    }

    func advanceGroup(by delta: Int = 1) {
        guard !groups.isEmpty else { return }
        let currentIndex = groups.firstIndex(where: { $0.id == activeGroupID }) ?? 0
        let nextIndex = (currentIndex + delta + groups.count) % groups.count
        let next = groups[nextIndex]
        activeGroupID = next.id
        focusedAssetID = next.keeperID ?? next.assets.first?.localIdentifier
    }

    func focusAsset(_ asset: ReviewAssetSnapshot, in group: ReviewGroupSnapshot) {
        activeGroupID = group.id
        focusedAssetID = asset.localIdentifier
    }

    var keptHistoryAssets: [ReviewAssetSnapshot] {
        snapshot.assets
            .filter { $0.decision == .keep || $0.decision == .favorite }
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
    }

    func reasonContext(for asset: ReviewAssetSnapshot, in group: ReviewGroupSnapshot) -> ReviewReasonContext {
        let keeper = group.assets.first(where: { $0.localIdentifier == group.keeperID })
        let closeCall = isCloseCallReason(for: asset, keeper: keeper, in: group)
        var differences: [String] = []
        if asset.localIdentifier == group.keeperID,
           let keeperEyes = asset.eyesOpenScore,
           group.assets.contains(where: { member in
               guard member.localIdentifier != asset.localIdentifier,
                     let peerEyes = member.eyesOpenScore else { return false }
               return keeperEyes - peerEyes >= VisionRefinementConfig.closeEyesDifference
           }) {
            differences.append("留下的这张睁眼更清楚")
        }
        if asset.localIdentifier == group.keeperID,
           group.assets.contains(where: { member in
               guard member.localIdentifier != asset.localIdentifier,
                     let memberFaceSharpness = member.faceSharpnessScore,
                     let assetFaceSharpness = asset.faceSharpnessScore else { return false }
               return memberFaceSharpness + VisionRefinementConfig.closeFaceSharpnessDifference < assetFaceSharpness
           }) {
            differences.append("留下的这张面部更清楚")
        }
        if asset.likelyEyesClosed == true { differences.append("更可能闭着眼睛") }
        if let assetSharpness = asset.blockSharpnessScore ?? asset.sharpnessScore,
           let keeperSharpness = keeper?.blockSharpnessScore ?? keeper?.sharpnessScore,
           assetSharpness < keeperSharpness * 0.8 {
            differences.append("主体细节更弱")
        }
        if let faceSharpness = asset.faceSharpnessScore, let keeperFaceSharpness = keeper?.faceSharpnessScore,
           faceSharpness + VisionRefinementConfig.closeFaceSharpnessDifference < keeperFaceSharpness {
            differences.append("面部更糊一些")
        }
        if let clipped = asset.brightClippingShare, let keeperClipped = keeper?.brightClippingShare,
           clipped > keeperClipped + 0.05 {
            differences.append("过曝高光占比 \(clipped.formatted(.percent.precision(.fractionLength(0))))，保留项为 \(keeperClipped.formatted(.percent.precision(.fractionLength(0))))")
        }
        if let clipped = asset.darkClippingShare, let keeperClipped = keeper?.darkClippingShare,
           clipped > keeperClipped + 0.05 {
            differences.append("欠曝暗部占比 \(clipped.formatted(.percent.precision(.fractionLength(0))))，保留项为 \(keeperClipped.formatted(.percent.precision(.fractionLength(0))))")
        }
        if let contrast = asset.contrastScore, let keeperContrast = keeper?.contrastScore,
           contrast < keeperContrast * 0.8 { differences.append("对比更弱") }
        if let keeper, asset.pixelWidth * asset.pixelHeight < keeper.pixelWidth * keeper.pixelHeight {
            differences.append("像素更少（\(asset.pixelWidth) × \(asset.pixelHeight)，保留项为 \(keeper.pixelWidth) × \(keeper.pixelHeight)）")
        }
        if keeper?.hasUserAdjustments == true && !asset.hasUserAdjustments { differences.append("这张未编辑，保留项有编辑记录") }
        if asset.localIdentifier != group.keeperID,
           let score = asset.qualityScore,
           let reference = keeper?.qualityScore,
           score < reference {
            let formatted = "\(score.formatted(.number.precision(.fractionLength(0)))) 对 \(reference.formatted(.number.precision(.fractionLength(0))))"
            if score + 8 <= reference {
                differences.append("综合质量评分较低（\(formatted)）")
            } else {
                differences.append("综合质量略低（\(formatted)）")
            }
        }
        let groupSuggestion = asset.suggestions.first { $0.groupID == group.id }
        let groupReason: String
        if groupSuggestion?.kindRaw == SuggestionKind.exactDuplicate.rawValue {
            let isLive = asset.mediaKind == AnalyzableKind.livePhoto.rawValue
                || keeper?.mediaKind == AnalyzableKind.livePhoto.rawValue
            groupReason = isLive
                ? "静态画面文件完全一致。请预览 Live Photo 的动态片段再决定"
                : "静图文件完全一致，保留项已有同样的静图内容"
        } else {
            groupReason = groupSuggestion?.reason ?? group.reason
        }
        return ReviewReasonContext(
            isKeeper: asset.localIdentifier == group.keeperID,
            isDeleteCandidate: group.suggestedDeletes.contains(asset.localIdentifier),
            isSkipped: asset.decision == .ignore,
            groupReason: groupReason,
            protections: protections(for: asset),
            differences: differences,
            isCloseCall: closeCall,
            isEdited: asset.hasUserAdjustments,
            isSystemFavorite: asset.isSystemFavorite
        )
    }

    /// Keeper: close if any peer is close. Non-keeper: close only vs keeper for this asset.
    private func isCloseCallReason(
        for asset: ReviewAssetSnapshot,
        keeper: ReviewAssetSnapshot?,
        in group: ReviewGroupSnapshot
    ) -> Bool {
        guard let keeper else { return false }
        let keeperCandidate = reviewCandidate(for: keeper)
        if asset.localIdentifier == keeper.localIdentifier {
            return group.assets.contains { member in
                member.localIdentifier != keeper.localIdentifier
                    && isCloseCallReview(reviewCandidate(for: member), keeperCandidate)
            }
        }
        return isCloseCallReview(reviewCandidate(for: asset), keeperCandidate)
    }

    private func reviewCandidate(for asset: ReviewAssetSnapshot) -> ReviewCandidate {
        ReviewCandidate(
            id: asset.localIdentifier,
            pixelCount: asset.pixelWidth * asset.pixelHeight,
            sharpness: asset.blockSharpnessScore ?? asset.sharpnessScore,
            qualityScore: asset.qualityScore,
            aestheticsScore: asset.aestheticsScore,
            eyesOpenScore: asset.eyesOpenScore,
            faceSharpnessScore: asset.faceSharpnessScore,
            isEdited: asset.hasUserAdjustments,
            isSystemFavorite: asset.isSystemFavorite,
            protections: protections(for: asset)
        )
    }

    func confirmationReason(for asset: ReviewAssetSnapshot) -> String {
        guard let groupID = confirmationGroupIDs[asset.localIdentifier],
              let group = groups.first(where: { $0.id == groupID }) else {
            let qualityReasons = asset.suggestions
                .filter { $0.kindRaw == SuggestionKind.captureQuality.rawValue }
                .map(\.reason)
            if !qualityReasons.isEmpty { return qualityReasons.joined(separator: "，") }
            return "你手动加入了确认清单。"
        }
        return reviewFocusReason(reasonContext(for: asset, in: group))
    }

    func confirmationReason(localIdentifier: String) -> String {
        guard let asset = snapshot.assets.first(where: { $0.localIdentifier == localIdentifier }) else {
            return "你从相册手动加入了确认清单。"
        }
        return confirmationReason(for: asset)
    }

    func setFocusedDecision(_ intent: ReviewIntent, in group: ReviewGroupSnapshot) {
        guard let identifier = focusedAssetID,
              let asset = group.assets.first(where: { $0.localIdentifier == identifier }) else { return }
        setDecision(intent, for: asset)
    }

    func openGroup(_ group: ReviewGroupSnapshot) {
        selectedGroup = group
    }

    func setDecision(_ intent: ReviewIntent, for asset: ReviewAssetSnapshot) {
        do {
            try repository.setDecision(localIdentifier: asset.localIdentifier, intent: intent)
            if intent == .keep || intent == .favorite {
                for group in groups where group.assets.contains(where: { $0.localIdentifier == asset.localIdentifier }) {
                    keeperByGroupID[group.id] = asset.localIdentifier
                }
            }
            if intent == .keep || intent == .favorite || intent == .ignore || intent == .deleted {
                selectedIdentifiers.remove(asset.localIdentifier)
            }
            load()
        } catch {
            statusMessage = "保存决定失败：\(error.localizedDescription)"
        }
    }

    func openInPhotosApp() {
        Task { @MainActor in
            switch await OpenInPhotosApp.open() {
            case .success:
                statusMessage = "已打开照片 App。系统未提供跳到单张的公开接口，请自行定位。"
            case .failure:
                statusMessage = "无法打开照片 App。"
            }
        }
    }

    func clearDecision(for asset: ReviewAssetSnapshot) {
        do {
            try repository.clearDecision(localIdentifier: asset.localIdentifier)
            for group in groups where keeperByGroupID[group.id] == asset.localIdentifier {
                keeperByGroupID[group.id] = nil
            }
            load()
        } catch {
            statusMessage = "清除决定失败：\(error.localizedDescription)"
        }
    }

    func toggleFavorite(for asset: ReviewAssetSnapshot) {
        if asset.decision == .favorite {
            clearDecision(for: asset)
        } else {
            setDecision(.favorite, for: asset)
        }
    }

    func assign(tag: ReviewTagSnapshot, to asset: ReviewAssetSnapshot, assigned: Bool) {
        do {
            try repository.assignTag(id: tag.id, to: asset.localIdentifier, assigned: assigned)
            load()
        } catch {
            statusMessage = "保存标签失败：\(error.localizedDescription)"
        }
    }

    func createTag(_ name: String) {
        do { try repository.createTag(name: name); load() }
        catch { statusMessage = "创建标签失败：\(error.localizedDescription)" }
    }

    func deleteTag(_ tag: ReviewTagSnapshot) {
        do { try repository.deleteTag(id: tag.id); load() }
        catch { statusMessage = "删除标签失败：\(error.localizedDescription)" }
    }

    func clearAnalysis() {
        guard !isScanRunning, !isDeleting else {
            statusMessage = "扫描进行中，结束后再清除分析数据。"
            return
        }
        do {
            try repository.clearAnalysisAndSuggestions()
            try deviceLocalRepository?.clearVisionTieBreakSignals()
            selectedIdentifiers.removeAll()
            confirmationGroupIDs.removeAll()
            load()
            statusMessage = "分析和系统建议已清除，用户决定、收藏和标签已保留。"
        } catch {
            statusMessage = "清除失败：\(error.localizedDescription)"
        }
    }

    func clearAllLocalData() {
        guard !isScanRunning, !isDeleting else {
            statusMessage = "请等当前操作完成后再清空。"
            return
        }
        do {
            try deviceLocalRepository?.clearAllLocalData()
            try repository.clearAllLocalData()
            if let syncContainer { try SyncRepository(context: ModelContext(syncContainer)).clearAll() }
            selectedIdentifiers.removeAll()
            confirmationGroupIDs.removeAll()
            keeperByGroupID.removeAll()
            activeGroupID = nil
            focusedAssetID = nil
            selectedGroup = nil
            load()
            statusMessage = "PhotoMind 本机记录已清空，可以重新扫描。"
        } catch {
            load()
            statusMessage = "清空失败：\(error.localizedDescription)"
        }
    }

    func confirmIdentity(_ item: IdentityConfirmationItem, localIdentifier: String) {
        do {
            try syncReconciler?.confirm(item: item, boundLocalIdentifier: localIdentifier)
            load()
        } catch { statusMessage = "匹配确认失败：\(error.localizedDescription)" }
    }

    func skipIdentity(_ item: IdentityConfirmationItem) {
        do {
            try syncReconciler?.skip(item: item)
            pendingConfirmations.removeAll { $0.id == item.id }
        } catch { statusMessage = "跳过匹配失败：\(error.localizedDescription)" }
    }

    func confirmDeletion() async {
        pruneProtectedSelections()
        guard !selectedIdentifiers.isEmpty else { return }
        guard !isDeleting else {
            statusMessage = "正在删除，请稍候。"
            return
        }
        isDeleting = true
        defer { isDeleting = false }
        let identifiers = selectedIdentifiers.sorted()
        let records = identifiers.map(deletionRecordInput(for:))
        do {
            let deleted = try await PhotoLibraryDeletion.delete(localIdentifiers: identifiers)
            selectedIdentifiers.subtract(deleted)
            do {
                try repository.recordSuccessfulDeletions(records.filter { deleted.contains($0.localIdentifier) })
            } catch {
                isShowingDeletionSheet = false
                load()
                statusMessage = "照片已删除，但删除记录保存失败：\(error.localizedDescription)"
                return
            }
            isShowingDeletionSheet = false
            load()
            statusMessage = "已删除 \(deleted.count) 项，照片已进入「最近删除」。"
        } catch {
            isShowingDeletionSheet = false
            statusMessage = "删除失败，所选项目未更改：\(error.localizedDescription)"
        }
    }

    private func protections(for asset: ReviewAssetSnapshot) -> DeleteProtection {
        var result: DeleteProtection = []
        if asset.isSystemFavorite { result.insert(.systemFavorite) }
        if photoAlbumMembers.contains(asset.localIdentifier) { result.insert(.memberOfUserAlbum) }
        if asset.isHidden { result.insert(.hidden) }
        if asset.decision == .keep || asset.decision == .favorite { result.insert(.userKept) }
        return result
    }

    private func pruneProtectedSelections() {
        let hiddenIDs = Set(libraryPhotos.filter(\.isHidden).map(\.localIdentifier))
            .union(manualVideos.filter(\.isHidden).map(\.localIdentifier))
        selectedIdentifiers = selectedIdentifiers.filter { identifier in
            !hiddenIDs.contains(identifier)
        }
    }

    private func toggle(_ identifier: String) {
        if selectedIdentifiers.contains(identifier) { selectedIdentifiers.remove(identifier) }
        else { selectedIdentifiers.insert(identifier) }
    }

    func estimate() -> StorageEstimate {
        let selectedPhotos = libraryPhotos.filter { selectedIdentifiers.contains($0.localIdentifier) }
        let recordsByIdentifier = Dictionary(uniqueKeysWithValues: snapshot.assets.map { ($0.localIdentifier, $0) })
        let videoIDs = Set(manualVideos.map(\.localIdentifier))
        let selectedVideos = selectedIdentifiers.intersection(videoIDs)
        let photoCounts = selectedPhotos.flatMap { asset -> [Int64?] in
            if asset.mediaSubtypes.contains(.photoLive) {
                return [nil, recordsByIdentifier[asset.localIdentifier]?.pairedVideoBytes]
            }
            return [nil]
        }
        return storageEstimate(byteCounts: photoCounts + selectedVideos.map { _ in nil })
    }

}

private struct ReviewPhotoAccessPage: View {
    @ObservedObject var model: ReviewCenterModel

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("PhotoMind")
                .font(.system(size: 29, weight: .bold))
            Text(PhotoAccessCopy.purpose)
            Text(PhotoAccessCopy.livePhotoNote)
            Text(PhotoAccessCopy.statusLine(model.accessState))
                .fontWeight(.semibold)
            if model.accessState == .limited {
                Text(PhotoAccessCopy.limitedNote)
            }
            if model.accessState == .notDetermined || model.accessState == .denied {
                Button("允许访问照片") { model.requestPhotoAccess() }
                    .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .font(.system(size: 15))
        .foregroundStyle(ReviewPalette.ink)
        .padding(24)
        .frame(maxWidth: 600, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity)
    }
}

private enum ReviewPalette {
    static let paper = Color(red: 0.91, green: 0.88, blue: 0.82)
    static let paperShade = Color(red: 0.86, green: 0.82, blue: 0.75)
    static let ink = Color(red: 0.08, green: 0.07, blue: 0.06)
    static let frame = Color(red: 0.08, green: 0.075, blue: 0.06)
    static let cream = Color(red: 0.96, green: 0.91, blue: 0.79)
}

private enum ReviewDestination: Hashable {
    case film
    case confirmation
    case library
}

private struct ReviewDock: View {
    @Binding var destination: ReviewDestination
    let selectedCount: Int
    let actionTitle: String
    let isActionDisabled: Bool
    var secondaryActionTitle = ""
    var secondaryAction: () -> Void = {}
    var isLibrarySelecting = false
    var librarySelectionCount = 0
    var libraryDeleteAction: () -> Void = {}
    var libraryAddAction: () -> Void = {}
    let action: () -> Void

    var body: some View {
        VStack(spacing: 9) {
            if destination == .library && isLibrarySelecting {
                HStack(spacing: 8) {
                    Button("加入待删除", action: libraryAddAction)
                        .font(.system(size: 14, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(.ultraThinMaterial, in: Capsule())
                    Button("删除 \(librarySelectionCount) 项", role: .destructive, action: libraryDeleteAction)
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .frame(minHeight: 46)
                        .foregroundStyle(.white)
                        .background(Color.red.opacity(0.84), in: Capsule())
                        .disabled(librarySelectionCount == 0)
                        .opacity(librarySelectionCount == 0 ? 0.48 : 1)
                }
                .frame(maxWidth: 420)
            } else if !actionTitle.isEmpty {
                HStack(spacing: 8) {
                    if !secondaryActionTitle.isEmpty {
                        Button(secondaryActionTitle, action: secondaryAction)
                            .font(.system(size: 14, weight: .medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    actionButton
                }
                .frame(maxWidth: 420)
            }
            tabBar
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var actionButton: some View {
        if !actionTitle.isEmpty {
            Button(action: action) {
                HStack(spacing: 8) {
                    if actionTitle == "确认删除" || actionTitle == "正在删除…" {
                        Image(systemName: "trash")
                    }
                    Text(actionTitle)
                    if destination == .confirmation && selectedCount > 0 {
                        Text("· \(selectedCount)")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 15, weight: .semibold))
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(minHeight: 46)
                .foregroundStyle(ReviewPalette.ink)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.76), lineWidth: 1))
                .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
            }
            .buttonStyle(.plain)
            .disabled(isActionDisabled)
            .opacity(isActionDisabled ? 0.48 : 1)
        }
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            tab(.film, title: "底片", symbol: "film")
            tab(.confirmation, title: "确认", symbol: "checkmark")
            tab(.library, title: "相册", symbol: "square.grid.2x2")
        }
        .padding(5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.8), lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .frame(maxWidth: .infinity)
    }

    private func tab(_ value: ReviewDestination, title: String, symbol: String) -> some View {
        Button { destination = value } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                if value == .confirmation && selectedCount > 0 {
                    Text("\(selectedCount)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                }
            }
            .font(.system(size: 14, weight: destination == value ? .semibold : .medium))
            .foregroundStyle(ReviewPalette.ink)
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
            .background {
                if destination == value {
                    Capsule().fill(.white.opacity(0.73))
                        .shadow(color: .black.opacity(0.07), radius: 2, y: 1)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct CompactFilmPage: View {
    @ObservedObject var model: ReviewCenterModel
    let onScan: (@MainActor () async throws -> ExactDuplicateScanResult)?
    let onVisualAnalysis: (@MainActor () async throws -> VisualAnalysisResult)?
    let onOpenLibrary: () -> Void
    @State private var isShowingZoom = false
    @State private var isShowingScanConfirm = false
    @State private var includesCaptureQuality = true

    private var activeGroup: ReviewGroupSnapshot? {
        model.groups.first(where: { $0.id == model.activeGroupID }) ?? model.groups.first
    }

    private var focusedAsset: ReviewAssetSnapshot? {
        if model.filmQueueMode == .captureQuality {
            return model.captureQualityQueue.first(where: { $0.localIdentifier == model.focusedAssetID }) ?? model.captureQualityQueue.first
        }
        if model.filmQueueMode == .documents {
            return model.documentQueue.first(where: { $0.localIdentifier == model.focusedAssetID }) ?? model.documentQueue.first
        }
        guard let group = activeGroup else { return nil }
        if let focused = model.focusedAssetID,
           let match = group.assets.first(where: { $0.localIdentifier == focused }) {
            return match
        }
        return group.assets.first(where: { $0.localIdentifier == group.keeperID }) ?? group.assets.first
    }

    var body: some View {
        Group {
            if model.filmQueueMode == .groups {
                if model.groups.isEmpty {
                    startPage
                } else if let group = activeGroup, let asset = focusedAsset {
                    groupsWorkbench(group: group, asset: asset)
                } else {
                    startPage
                }
            } else if let asset = focusedAsset {
                if model.filmQueueMode == .documents {
                    documentWorkbench(asset: asset)
                } else {
                    captureQualityWorkbench(asset: asset)
                }
            } else {
                startPage
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $isShowingZoom) {
            if let asset = focusedAsset {
                ReviewZoomCover(
                    localIdentifier: asset.localIdentifier,
                    isLivePhoto: asset.mediaKind == AnalyzableKind.livePhoto.rawValue,
                    isPresented: $isShowingZoom,
                    onOpenInPhotos: model.openInPhotosApp
                )
            }
        }
        #else
        .sheet(isPresented: $isShowingZoom) {
            if let asset = focusedAsset {
                ReviewZoomCover(
                    localIdentifier: asset.localIdentifier,
                    isLivePhoto: asset.mediaKind == AnalyzableKind.livePhoto.rawValue,
                    isPresented: $isShowingZoom,
                    onOpenInPhotos: model.openInPhotosApp
                )
                .frame(minWidth: 720, minHeight: 520)
            }
        }
        #endif
    }

    private var startPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("开始整理")
                .font(.system(size: 28, weight: .bold))
                .tracking(-0.6)
            Text("在本机分析重复、相似与拍摄质量，帮助你检查照片。不会自动删除。")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                isShowingScanConfirm = true
            } label: {
                Text(model.isScanRunning ? "正在扫描…" : "开始扫描")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(ReviewPalette.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(ReviewPalette.cream)
            }
            .buttonStyle(.plain)
            .disabled(model.isScanRunning)
            Button("仅检查拍摄质量") {
                model.startCaptureQualityScan()
            }
            .font(.system(size: 14, weight: .medium))
            .disabled(model.isScanRunning)
            Button("去相册看看整卷", action: onOpenLibrary)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(ReviewPalette.ink)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 124)
        .sheet(isPresented: $isShowingScanConfirm) {
            ScanConfirmationSheet(
                includesCaptureQuality: $includesCaptureQuality,
                onCancel: { isShowingScanConfirm = false },
                onStart: {
                    isShowingScanConfirm = false
                    model.startFullLibraryScan(
                        exact: onScan,
                        visual: onVisualAnalysis,
                        includeCaptureQuality: includesCaptureQuality
                    )
                }
            )
        }
    }

    private func groupsWorkbench(group: ReviewGroupSnapshot, asset: ReviewAssetSnapshot) -> some View {
        let context = model.reasonContext(for: asset, in: group)
        let comparisonLines = reviewComparisonLines(context)
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                groupStrip
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(group.title)
                        .font(.system(size: 20, weight: .bold))
                        .tracking(-0.4)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Button("上一组", systemImage: "arrow.left") { model.advanceGroup(by: -1) }
                        .font(.system(size: 13, weight: .medium))
                        .labelStyle(.titleAndIcon)
                        .disabled(model.groups.count < 2)
                    Button("下一组", systemImage: "arrow.right") { model.advanceGroup(by: 1) }
                        .font(.system(size: 13, weight: .medium))
                        .labelStyle(.titleAndIcon)
                        .disabled(model.groups.count < 2)
                }
                Button { isShowingZoom = true } label: {
                    ZStack(alignment: .topTrailing) {
                        ReviewLargeImage(
                            localIdentifier: asset.localIdentifier,
                            isLivePhoto: asset.mediaKind == AnalyzableKind.livePhoto.rawValue,
                            targetSize: CGSize(width: 1400, height: 1400),
                            allowsNetworkAccess: true
                        )
                        .id(asset.localIdentifier)
                        .frame(maxWidth: .infinity)
                        .frame(height: 260)
                        .background(ReviewPalette.paperShade)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(ReviewPalette.ink.opacity(0.12), lineWidth: 1)
                        }
                        if asset.mediaKind == AnalyzableKind.livePhoto.rawValue {
                            Label("LIVE", systemImage: "livephoto")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(.black.opacity(0.55), in: Capsule())
                                .padding(10)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("放大查看")

                // Spec: reason sits under the hero so comparison copy stays above the fold.
                VStack(alignment: .leading, spacing: 6) {
                    Text(reviewShortLabel(context))
                        .font(.system(size: 16, weight: .semibold))
                    Text(reviewFocusReason(context))
                        .font(.system(size: 14))
                        .fixedSize(horizontal: false, vertical: true)
                    if !comparisonLines.isEmpty, !context.isKeeper {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(comparisonLines.enumerated()), id: \.offset) { index, line in
                                Text("· \(line)")
                                    .font(.system(size: 13))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.top, 2)
                    }
                    if group.suggestedDeletes.isEmpty {
                        Text(context.isKeeper
                             ? "点另一张照片，可手动加入待删除；受保护的不会被系统自动勾选。"
                             : "这张没有被系统标成可删除，你仍可用下方按钮手动加入待删除。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(ReviewPalette.ink)

                FilmContactSheet(
                    group: group,
                    model: model,
                    compact: true,
                    thumbnailHeight: 64,
                    showLabels: true,
                    tapFocuses: true
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 124)
        }
        .id(group.id)
    }

    private var groupStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.groups) { group in
                    Button { model.activeGroupID = group.id } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.title.replacingOccurrences(of: " · \(group.assets.count) 张", with: ""))
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                            Text("\(group.assets.count) 张")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                            FilmStripPreview(group: group, thumbnailHeight: 42)
                                .frame(width: 156)
                        }
                        .padding(7)
                        .background(model.activeGroupID == group.id ? ReviewPalette.paperShade : .white.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func captureQualityWorkbench(asset: ReviewAssetSnapshot) -> some View {
        let reasons = asset.suggestions
            .filter { $0.kindRaw == SuggestionKind.captureQuality.rawValue }
            .map(\.reason)
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.captureQualityQueue) { item in
                            Button { model.focusCaptureQualityAsset(item) } label: {
                                VStack(spacing: 4) {
                                    ReviewThumbnail(localIdentifier: item.localIdentifier)
                                        .frame(width: 62, height: 62)
                                        .clipped()
                                    Text(item.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? "日期未知")
                                        .font(.system(size: 9))
                                        .lineLimit(1)
                                }
                                .padding(4)
                                .background(item.localIdentifier == asset.localIdentifier ? ReviewPalette.paperShade : .clear, in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                HStack {
                    Text("拍摄质量 · \(asset.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? "日期未知")")
                        .font(.system(size: 18, weight: .bold))
                    Spacer()
                    Button("上一张", systemImage: "arrow.left") { model.advanceCaptureQuality(by: -1) }
                        .labelStyle(.titleAndIcon)
                        .disabled(model.captureQualityQueue.count < 2)
                    Button("下一张", systemImage: "arrow.right") { model.advanceCaptureQuality(by: 1) }
                        .labelStyle(.titleAndIcon)
                        .disabled(model.captureQualityQueue.count < 2)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("检查结果")
                        .font(.system(size: 16, weight: .semibold))
                    ForEach(Array(reasons.enumerated()), id: \.offset) { _, reason in
                        Text("· \(reason)")
                            .font(.system(size: 14))
                    }
                }
                .foregroundStyle(ReviewPalette.ink)
                Button { isShowingZoom = true } label: {
                    ReviewLargeImage(
                        localIdentifier: asset.localIdentifier,
                        isLivePhoto: asset.mediaKind == AnalyzableKind.livePhoto.rawValue,
                        targetSize: CGSize(width: 1400, height: 1400),
                        allowsNetworkAccess: true
                    )
                    .id(asset.localIdentifier)
                    .frame(maxWidth: .infinity)
                    .frame(height: 300)
                    .background(ReviewPalette.paperShade)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 124)
        }
        .id(asset.localIdentifier)
    }

    private func documentWorkbench(asset: ReviewAssetSnapshot) -> some View {
        VStack(spacing: 14) {
            Color.clear
                .overlay {
                    ReviewLargeImage(
                        localIdentifier: asset.localIdentifier,
                        isLivePhoto: asset.mediaKind == AnalyzableKind.livePhoto.rawValue,
                        targetSize: CGSize(width: 1400, height: 1400),
                        allowsNetworkAccess: true
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ReviewPalette.paperShade)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("文档整理 · 白底文字页不会进入拍摄质量建议")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("忽略") { model.setDecision(.ignore, for: asset) }
                Button("加入待删除") { model.addCaptureQualityToConfirmation([asset.localIdentifier]) }
                    .buttonStyle(.borderedProminent)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .padding(.bottom, 88)
    }

}

private struct ScanConfirmationSheet: View {
    @Binding var includesCaptureQuality: Bool
    let onCancel: () -> Void
    let onStart: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("将在本机查找完全重复与相似照片，不会自动删除。扫描时可切换页面，进度会显示在顶部。")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                Toggle("包含拍摄质量扫描", isOn: $includesCaptureQuality)
                    .font(.system(size: 15, weight: .medium))
                Spacer()
                Button("开始扫描", action: onStart)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(ReviewPalette.ink, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(ReviewPalette.cream)
                    .buttonStyle(.plain)
            }
            .padding(22)
            .navigationTitle("开始本地扫描")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
            }
        }
#if os(iOS)
        .presentationDetents([.medium])
#else
        .frame(minWidth: 420, minHeight: 300)
#endif
    }
}

/// Custom tabs — macOS `.pickerStyle(.segmented)` overflows in a ~286pt sidebar and paints
/// a clipped vertical remnant of the segment titles along the leading edge.
private struct FilmQueueModeTabs: View {
    let mode: FilmQueueMode
    let onSelect: (FilmQueueMode) -> Void

    var body: some View {
        HStack(spacing: 3) {
            tab(.groups, title: "重复与相似")
            tab(.captureQuality, title: "拍摄质量")
            tab(.documents, title: "文档整理")
        }
        .padding(3)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func tab(_ value: FilmQueueMode, title: String) -> some View {
        Button {
            onSelect(value)
        } label: {
            Text(title)
                .font(.system(size: 12, weight: mode == value ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(ReviewPalette.ink)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background {
                    if mode == value {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(.white)
                            .shadow(color: .black.opacity(0.06), radius: 1, y: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct RegularFilmPage: View {
    @ObservedObject var model: ReviewCenterModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("今天这条")
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.5)
                Text("点左边选一组，到右边看全。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
                FilmQueueModeTabs(mode: model.filmQueueMode) { mode in
                    guard mode != model.filmQueueMode else { return }
                    model.setFilmQueueMode(mode)
                }
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if model.filmQueueMode == .groups {
                            ForEach(model.groups) { group in
                            Button { model.activeGroupID = group.id } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(group.title.replacingOccurrences(of: " · \(group.assets.count) 张", with: ""))
                                            .font(.system(size: 14, weight: .semibold))
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        Text("\(group.assets.count) 格")
                                            .font(.system(size: 11, design: .monospaced))
                                    }
                                    Text(group.reason)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    FilmStripPreview(group: group, thumbnailHeight: 52)
                                }
                                .foregroundStyle(ReviewPalette.ink)
                                .padding(8)
                                .background(model.activeGroupID == group.id ? ReviewPalette.paperShade : .clear, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                            }
                        } else if model.filmQueueMode == .captureQuality {
                            ForEach(model.captureQualityQueue) { asset in
                                Button { model.focusCaptureQualityAsset(asset) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(asset.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "日期未知")
                                            .font(.system(size: 13, weight: .semibold))
                                        Text(asset.suggestions.first(where: { $0.kindRaw == SuggestionKind.captureQuality.rawValue })?.reason ?? "拍摄质量待查看")
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                        ReviewThumbnail(localIdentifier: asset.localIdentifier)
                                            .frame(height: 88)
                                            .frame(maxWidth: .infinity)
                                            .clipped()
                                    }
                                    .foregroundStyle(ReviewPalette.ink)
                                    .padding(8)
                                    .background(model.focusedAssetID == asset.localIdentifier ? ReviewPalette.paperShade : .clear, in: RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                            }
                        } else {
                            ForEach(model.documentQueue) { asset in
                                Button { model.focusedAssetID = asset.localIdentifier } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(asset.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "日期未知")
                                            .font(.system(size: 13, weight: .semibold))
                                        Text("文档或白底文字页")
                                            .font(.system(size: 12)).foregroundStyle(.secondary)
                                        ReviewThumbnail(localIdentifier: asset.localIdentifier)
                                            .frame(height: 88).frame(maxWidth: .infinity).clipped()
                                    }
                                    .foregroundStyle(ReviewPalette.ink).padding(8)
                                    .background(model.focusedAssetID == asset.localIdentifier ? ReviewPalette.paperShade : .clear, in: RoundedRectangle(cornerRadius: 12))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .frame(width: 300, alignment: .topLeading)
            .fixedSize(horizontal: true, vertical: false)
            .clipped()
            .zIndex(1)

            Rectangle()
                .fill(ReviewPalette.ink.opacity(0.12))
                .frame(width: 1)
                .zIndex(1)

            Group {
                if model.filmQueueMode == .groups,
                   let group = model.groups.first(where: { $0.id == model.activeGroupID }) {
                    RegularFilmDetail(group: group, model: model)
                        .id(group.id)
                } else if model.filmQueueMode == .captureQuality,
                          let asset = model.captureQualityQueue.first(where: { $0.localIdentifier == model.focusedAssetID })
                            ?? model.captureQualityQueue.first {
                    RegularCaptureQualityDetail(asset: asset, model: model)
                        .id(asset.localIdentifier)
                } else if model.filmQueueMode == .documents,
                          let asset = model.documentQueue.first(where: { $0.localIdentifier == model.focusedAssetID }) ?? model.documentQueue.first {
                    RegularDocumentDetail(asset: asset, model: model)
                        .id(asset.localIdentifier)
                } else {
                    ContentUnavailableView(emptyQueueTitle(model.filmQueueMode), systemImage: "checkmark.circle")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ReviewPalette.paper)
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }
}

private func emptyQueueTitle(_ mode: FilmQueueMode) -> String {
    switch mode {
    case .groups: "还没有可审核的重复组"
    case .captureQuality: "没有待查看的拍摄质量照片"
    case .documents: "没有待整理的文档"
    }
}

private struct RegularDocumentDetail: View {
    let asset: ReviewAssetSnapshot
    @ObservedObject var model: ReviewCenterModel

    var body: some View {
        VStack(spacing: 14) {
            Color.clear
                .overlay {
                    ReviewLargeImage(
                        localIdentifier: asset.localIdentifier,
                        isLivePhoto: asset.mediaKind == AnalyzableKind.livePhoto.rawValue,
                        targetSize: CGSize(width: 1600, height: 1600),
                        allowsNetworkAccess: true
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ReviewPalette.paperShade)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("文档或白底文字页已从拍摄质量队列分流。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("忽略") { model.setDecision(.ignore, for: asset) }
                Button("加入待删除") { model.addCaptureQualityToConfirmation([asset.localIdentifier]) }
                    .buttonStyle(.borderedProminent)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .padding(.bottom, 88)
    }
}

private struct RegularCaptureQualityDetail: View {
    let asset: ReviewAssetSnapshot
    @ObservedObject var model: ReviewCenterModel

    private var qualityReasons: [String] {
        asset.suggestions
            .filter { $0.kindRaw == SuggestionKind.captureQuality.rawValue }
            .map(\.reason)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("拍摄质量")
                        .font(.system(size: 24, weight: .bold))
                    Text(asset.creationDate?.formatted(date: .long, time: .shortened) ?? "日期未知")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }

                if !qualityReasons.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(qualityReasons.enumerated()), id: \.offset) { entry in
                            Text("· \(entry.element)")
                                .font(.system(size: 14))
                        }
                    }
                    .foregroundStyle(ReviewPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                }

                ReviewLargeImage(
                    localIdentifier: asset.localIdentifier,
                    isLivePhoto: asset.mediaKind == AnalyzableKind.livePhoto.rawValue,
                    targetSize: CGSize(width: 1600, height: 1600),
                    allowsNetworkAccess: true
                )
                .frame(maxWidth: .infinity)
                .frame(minHeight: 360)
                .background(ReviewPalette.paperShade)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(18)
            .padding(.bottom, 132)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct RegularFilmDetail: View {
    let group: ReviewGroupSnapshot
    @ObservedObject var model: ReviewCenterModel

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(group.title.replacingOccurrences(of: " · \(group.assets.count) 张", with: ""))
                    .font(.system(size: 26, weight: .bold))
                    .tracking(-0.7)
                    .lineLimit(1)
                Spacer()
                Text("\(group.assets.count) 格")
                    .font(.system(size: 12, design: .monospaced))
            }
            HStack {
                Text("\(group.reason)。浅色框是留下的那一格。")
                Spacer()
            }
            .font(.system(size: 14))
            .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                if model.focusedAssetID != nil {
                    Button("保留") { model.setFocusedDecision(.keep, in: group) }
                        .keyboardShortcut("k")
                    Button("跳过") { model.setFocusedDecision(.ignore, in: group) }
                        .keyboardShortcut("s")
                }
                Button("上一组", systemImage: "arrow.left") { model.advanceGroup(by: -1) }
                    .labelStyle(.titleAndIcon)
                    .keyboardShortcut(.leftArrow)
                    .disabled(model.groups.count < 2)
                Button("下一组", systemImage: "arrow.right") { model.advanceGroup(by: 1) }
                    .labelStyle(.titleAndIcon)
                    .keyboardShortcut(.rightArrow)
                    .disabled(model.groups.count < 2)
            }
            .buttonStyle(.plain)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(group.assets) { asset in
                        FilmPhotoFrame(
                            asset: asset,
                            index: group.assets.firstIndex(where: { $0.id == asset.id }) ?? 0,
                            isKeeper: group.keeperID == asset.localIdentifier,
                            isSelected: model.selectedIdentifiers.contains(asset.localIdentifier),
                            isProtected: !model.protectionReasons(for: asset).isEmpty,
                            reasonContext: model.reasonContext(for: asset, in: group),
                            onChoose: { model.chooseKeeper(asset, in: group) },
                            onToggleSelection: { model.toggleSelection(for: asset) },
                            onDecision: { model.setDecision($0, for: asset) },
                            onClearDecision: { model.clearDecision(for: asset) },
                            tags: model.snapshot.tags,
                            onTag: { model.assign(tag: $0, to: asset, assigned: $1) }
                        )
                    }
                }
                .padding(.vertical, 8)
                .padding(.bottom, 112)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FilmStripPreview: View {
    let group: ReviewGroupSnapshot
    var thumbnailHeight: CGFloat = 52

    var body: some View {
        HStack(spacing: 0) {
            SprocketRail(count: 3)
            HStack(spacing: 3) {
                ForEach(Array(group.assets.enumerated()), id: \.element.id) { index, asset in
                    ZStack(alignment: .topLeading) {
                        ReviewThumbnail(localIdentifier: asset.localIdentifier)
                            .id(asset.localIdentifier)
                            .frame(maxWidth: .infinity)
                            .frame(height: thumbnailHeight)
                            .clipped()
                        HStack(spacing: 3) {
                            Text("\(index + 1)")
                            if asset.mediaKind == AnalyzableKind.livePhoto.rawValue {
                                Image(systemName: "livephoto")
                            }
                        }
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.52))
                        .padding(3)
                    }
                    .overlay {
                        Rectangle().strokeBorder(group.keeperID == asset.localIdentifier ? ReviewPalette.cream : .clear, lineWidth: 2)
                    }
                }
            }
            SprocketRail(count: 3)
        }
        .padding(.vertical, 5)
        .background(ReviewPalette.frame)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct FilmContactSheet: View {
    let group: ReviewGroupSnapshot
    @ObservedObject var model: ReviewCenterModel
    var compact = false
    var thumbnailHeight: CGFloat = 82
    var showLabels = false
    var tapFocuses = false

    var body: some View {
        HStack(spacing: 0) {
            SprocketRail(count: compact ? 3 : 5)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 3) {
                    ForEach(Array(group.assets.enumerated()), id: \.element.id) { index, asset in
                        Button {
                            if tapFocuses {
                                model.focusAsset(asset, in: group)
                            } else {
                                model.chooseKeeper(asset, in: group)
                            }
                        } label: {
                            VStack(spacing: 4) {
                                ZStack(alignment: .topLeading) {
                                    ReviewThumbnail(localIdentifier: asset.localIdentifier)
                                        .id(asset.localIdentifier)
                                        .frame(width: max(56, thumbnailHeight * 0.85))
                                        .frame(height: thumbnailHeight)
                                        .clipped()
                                    HStack(spacing: 3) {
                                        Text("\(index + 1)")
                                        if asset.mediaKind == AnalyzableKind.livePhoto.rawValue {
                                            Image(systemName: "livephoto")
                                        }
                                    }
                                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 2)
                                    .background(.black.opacity(0.52))
                                    .padding(3)
                                }
                                .overlay {
                                    Rectangle().strokeBorder(
                                        focusBorder(for: asset),
                                        lineWidth: asset.localIdentifier == model.focusedAssetID || asset.localIdentifier == group.keeperID ? 2 : 0
                                    )
                                }
                                if showLabels {
                                    Text(reviewShortLabel(model.reasonContext(for: asset, in: group)))
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(ReviewPalette.cream.opacity(0.9))
                                        .lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("设为留下") { model.chooseKeeper(asset, in: group) }
                            Button("在照片 App 中查看") { model.openInPhotosApp() }
                            Button(model.selectedIdentifiers.contains(asset.localIdentifier) ? "从确认清单移除" : "加入确认清单") {
                                model.toggleSelection(for: asset)
                            }
                            Button("标记保留") { model.setDecision(.keep, for: asset) }
                            Button(asset.decision == .favorite ? "取消 PhotoMind 收藏" : "加入 PhotoMind 收藏") {
                                model.toggleFavorite(for: asset)
                            }
                            if asset.decision == .keep {
                                Button("取消保留决定") { model.clearDecision(for: asset) }
                            }
                            Menu("用户标签") {
                                ForEach(model.snapshot.tags) { tag in
                                    Toggle(tag.name, isOn: Binding(
                                        get: { asset.tags.contains(tag.name) },
                                        set: { model.assign(tag: tag, to: asset, assigned: $0) }
                                    ))
                                }
                                if model.snapshot.tags.isEmpty { Text("还没有标签") }
                            }
                        }
                    }
                }
            }
            SprocketRail(count: compact ? 3 : 5)
        }
        .padding(.vertical, 5)
        .background(ReviewPalette.frame)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func focusBorder(for asset: ReviewAssetSnapshot) -> Color {
        if asset.localIdentifier == group.keeperID { return ReviewPalette.cream }
        if asset.localIdentifier == model.focusedAssetID { return ReviewPalette.cream.opacity(0.55) }
        return .clear
    }
}

private struct FilmPhotoFrame: View {
    let asset: ReviewAssetSnapshot
    let index: Int
    let isKeeper: Bool
    let isSelected: Bool
    let isProtected: Bool
    let reasonContext: ReviewReasonContext
    let onChoose: () -> Void
    let onToggleSelection: () -> Void
    let onDecision: (ReviewIntent) -> Void
    let onClearDecision: () -> Void
    let tags: [ReviewTagSnapshot]
    let onTag: (ReviewTagSnapshot, Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            imageButton
            Text(reviewShortLabel(reasonContext))
                .font(.subheadline.weight(.semibold))
            Text(reviewFocusReason(reasonContext))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !reasonContext.isKeeper {
                ForEach(Array(reviewComparisonLines(reasonContext).enumerated()), id: \.offset) { _, line in
                    Text("· \(line)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var imageButton: some View {
        Button(action: onChoose) {
            ZStack(alignment: .topLeading) {
                    ZoomableReviewPhoto(localIdentifier: asset.localIdentifier)
                    .aspectRatio(3.0 / 2.0, contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .clipped()
                HStack(spacing: 5) {
                    Text("\(index + 1)")
                    if asset.mediaKind == AnalyzableKind.livePhoto.rawValue {
                        Image(systemName: "livephoto")
                    }
                    if isSelected { Image(systemName: "checkmark.circle.fill") }
                }
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 3))
                .padding(8)
                if isProtected {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ReviewPalette.cream)
                        .padding(8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .help("受保护，默认不会加入删除清单")
                }
            }
            .overlay {
                Rectangle().strokeBorder(isKeeper ? ReviewPalette.cream : .clear, lineWidth: 3)
            }
            .background(ReviewPalette.frame)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(isSelected ? "从确认清单移除" : "加入确认清单", action: onToggleSelection)
            Button("标记保留") { onDecision(.keep) }
            Button(asset.decision == .favorite ? "取消 PhotoMind 收藏" : "加入 PhotoMind 收藏") {
                if asset.decision == .favorite { onClearDecision() } else { onDecision(.favorite) }
            }
            Button("跳过这张") { onDecision(.ignore) }
            if asset.decision == .keep {
                Button("取消保留决定") { onClearDecision() }
            }
            Menu("用户标签") {
                ForEach(tags) { tag in
                    Toggle(tag.name, isOn: Binding(
                        get: { asset.tags.contains(tag.name) },
                        set: { onTag(tag, $0) }
                    ))
                }
                if tags.isEmpty { Text("还没有标签") }
            }
        }
    }
}

private struct SprocketRail: View {
    let count: Int

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1)
                    .fill(ReviewPalette.paper)
                    .frame(width: 10, height: 7)
                if count > 1 { Spacer(minLength: 2) }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 5)
    }
}

private enum ConfirmationPane: String, CaseIterable, Identifiable {
    case pending
    case kept

    var id: Self { self }
    var title: String {
        switch self {
        case .pending: "待删除"
        case .kept: "已留下"
        }
    }
}

private enum KeptHistoryFilter: String, CaseIterable, Identifiable {
    case all
    case recent
    case live
    case favorite

    var id: Self { self }
    var title: String {
        switch self {
        case .all: "全部"
        case .recent: "近 7 天"
        case .live: "Live"
        case .favorite: "收藏"
        }
    }
}

private enum LibraryAlbumFilter: String, CaseIterable, Identifiable {
    case photos
    case screenshots
    case videos

    var id: Self { self }
    var title: String {
        switch self {
        case .photos: "照片"
        case .screenshots: "截图"
        case .videos: "视频"
        }
    }
}

private struct PreviewRequest: Identifiable, Equatable {
    let id: String
    let isLivePhoto: Bool
    let isVideo: Bool

    init(localIdentifier: String, isLivePhoto: Bool, isVideo: Bool = false) {
        id = localIdentifier
        self.isLivePhoto = isLivePhoto
        self.isVideo = isVideo
    }
}

private struct ReviewConfirmationPage: View {
    @ObservedObject var model: ReviewCenterModel
    @State private var pane: ConfirmationPane = .pending
    @State private var historyFilter: KeptHistoryFilter = .all
    @State private var preview: PreviewRequest?

    private var selectedPhotos: [PHAsset] {
        model.libraryPhotos
            .filter { model.selectedIdentifiers.contains($0.localIdentifier) }
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
    }

    private func syncConfirmationPane(_ newPane: ConfirmationPane) {
        pane = newPane
        model.isConfirmationPendingPane = newPane == .pending
    }

    private var selectedVideos: [PHAsset] {
        model.manualVideos.filter { model.selectedIdentifiers.contains($0.localIdentifier) }
    }

    private var filteredKept: [ReviewAssetSnapshot] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? .distantPast
        return model.keptHistoryAssets.filter { asset in
            switch historyFilter {
            case .all:
                true
            case .recent:
                (asset.creationDate ?? .distantPast) >= cutoff
            case .live:
                asset.mediaKind == AnalyzableKind.livePhoto.rawValue
            case .favorite:
                asset.decision == .favorite || asset.isSystemFavorite
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(pane == .pending
                     ? (model.selectedIdentifiers.isEmpty ? "删除前确认" : "\(model.selectedIdentifiers.count) 项待确认")
                     : "已留下 · \(filteredKept.count)")
                    .font(.system(size: 25, weight: .bold))
                    .tracking(-0.6)
                Text(pane == .pending ? DeletionCopy.recentlyDeleted : "这里是你在审核里明确留下或收藏的照片，方便回看。点一项可放大预览。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18)

            Picker("确认分区", selection: Binding(
                get: { pane },
                set: { syncConfirmationPane($0) }
            )) {
                ForEach(ConfirmationPane.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 18)
            .onAppear { model.isConfirmationPendingPane = pane == .pending }

            if pane == .kept {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(KeptHistoryFilter.allCases) { filter in
                            Button(filter.title) { historyFilter = filter }
                                .font(.system(size: 13, weight: historyFilter == filter ? .semibold : .medium))
                                .foregroundStyle(historyFilter == filter ? ReviewPalette.cream : ReviewPalette.ink)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    historyFilter == filter ? ReviewPalette.ink : Color.white.opacity(0.45),
                                    in: Capsule()
                                )
                        }
                    }
                    .padding(.horizontal, 18)
                }
            }

            ScrollView {
                Group {
                    if pane == .pending {
                        pendingContent
                    } else {
                        keptContent
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 112)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.top, 14)
        .reviewPreview(item: $preview)
    }

    @ViewBuilder
    private var pendingContent: some View {
        let estimate = model.estimate()
        VStack(alignment: .leading, spacing: 12) {
            Text(estimate.knownBytes > 0
                 ? "可确认的 Live Photo 配对视频约 \(ByteCountFormatter.string(fromByteCount: estimate.knownBytes, countStyle: .file))。"
                 : "照片和视频原件大小暂不可确认。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if selectedPhotos.isEmpty && selectedVideos.isEmpty {
                ContentUnavailableView("确认清单还是空的", systemImage: "checkmark.circle")
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(selectedPhotos, id: \.localIdentifier) { asset in
                        confirmationRow(
                            localIdentifier: asset.localIdentifier,
                            title: asset.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "照片或截图",
                            subtitle: "\(asset.pixelWidth) × \(asset.pixelHeight)",
                            reason: model.confirmationReason(localIdentifier: asset.localIdentifier),
                            isLive: asset.mediaSubtypes.contains(.photoLive),
                            toggle: { model.toggleLibrarySelection(localIdentifier: asset.localIdentifier) }
                        )
                    }
                    ForEach(selectedVideos, id: \.localIdentifier) { video in
                        confirmationRow(
                            localIdentifier: video.localIdentifier,
                            title: video.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "普通视频",
                            subtitle: "来自相册 · 视频 · \(formattedDuration(video.duration))",
                            reason: nil,
                            isLive: false,
                            isVideo: true,
                            toggle: { model.toggleManualVideo(video, selected: false) }
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var keptContent: some View {
        if filteredKept.isEmpty {
            ContentUnavailableView("还没有留下记录", systemImage: "clock")
                .frame(maxWidth: .infinity, minHeight: 220)
        } else {
            LazyVStack(spacing: 10) {
                ForEach(filteredKept) { asset in
                    Button {
                        preview = PreviewRequest(
                            localIdentifier: asset.localIdentifier,
                            isLivePhoto: asset.mediaKind == AnalyzableKind.livePhoto.rawValue
                        )
                    } label: {
                        HStack(spacing: 10) {
                            ReviewThumbnail(localIdentifier: asset.localIdentifier)
                                .frame(width: 118, height: 78)
                                .clipped()
                            VStack(alignment: .leading, spacing: 4) {
                                Text(asset.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "照片")
                                    .font(.system(size: 13, weight: .medium))
                                Text(keptSubtitle(for: asset))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if asset.mediaKind == AnalyzableKind.livePhoto.rawValue {
                                Image(systemName: "livephoto")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(5)
                        .background(ReviewPalette.frame, in: RoundedRectangle(cornerRadius: 3))
                        .foregroundStyle(ReviewPalette.cream)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func keptSubtitle(for asset: ReviewAssetSnapshot) -> String {
        var parts = ["\(asset.pixelWidth) × \(asset.pixelHeight)"]
        if asset.decision == .favorite { parts.append("PhotoMind 收藏") }
        else if asset.decision == .keep { parts.append("已留下") }
        if asset.isSystemFavorite { parts.append("系统收藏") }
        return parts.joined(separator: " · ")
    }

    private func confirmationRow(
        localIdentifier: String,
        title: String,
        subtitle: String,
        reason: String?,
        isLive: Bool,
        isVideo: Bool = false,
        toggle: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Button {
                preview = PreviewRequest(localIdentifier: localIdentifier, isLivePhoto: isLive, isVideo: isVideo)
            } label: {
                ZStack(alignment: .topTrailing) {
                    ReviewThumbnail(localIdentifier: localIdentifier)
                        .frame(width: 118, height: 78)
                        .clipped()
                    if isLive {
                        Image(systemName: "livephoto")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(.black.opacity(0.5))
                            .padding(4)
                    } else if isVideo {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(.black.opacity(0.5))
                            .padding(4)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isVideo ? "播放视频" : "放大预览")

            Button {
                preview = PreviewRequest(localIdentifier: localIdentifier, isLivePhoto: isLive, isVideo: isVideo)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    if let reason {
                        Text(reason)
                            .font(.footnote)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button(action: toggle) {
                Image(systemName: "minus.circle")
                    .font(.system(size: 19))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("从确认清单移除")
        }
        .padding(5)
        .background(ReviewPalette.frame, in: RoundedRectangle(cornerRadius: 3))
        .foregroundStyle(ReviewPalette.cream)
    }
}

private struct ReviewLibraryPage: View {
    @ObservedObject var model: ReviewCenterModel
    @Binding var isSelecting: Bool
    @Binding var selection: Set<String>
    @State private var albumFilter: LibraryAlbumFilter = .photos
    @State private var preview: PreviewRequest?
    @State private var pendingDeleteID: String?

    private var photoAssets: [PHAsset] {
        model.libraryPhotos
            .filter { !$0.mediaSubtypes.contains(.photoScreenshot) }
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
    }

    private var screenshotAssets: [PHAsset] {
        model.libraryPhotos
            .filter { $0.mediaSubtypes.contains(.photoScreenshot) }
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
    }

    private var videoAssets: [PHAsset] {
        model.manualVideos.sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
    }

    private var displayedAssets: [PHAsset] {
        switch albumFilter {
        case .photos: photoAssets
        case .screenshots: screenshotAssets
        case .videos: videoAssets
        }
    }

    private var selectableDisplayedAssets: [PHAsset] {
        displayedAssets.filter { !$0.isHidden }
    }

    private var allDisplayedAssetsSelected: Bool {
        !selectableDisplayedAssets.isEmpty && selectableDisplayedAssets.allSatisfy { selection.contains($0.localIdentifier) }
    }

    private let columns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text("相册")
                    .font(.system(size: 28, weight: .bold))
                    .tracking(-0.6)
                Spacer()
                Text("\(displayedAssets.count)")
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(.secondary)
                Button(isSelecting ? "完成" : "选择") {
                    isSelecting.toggle()
                    if !isSelecting { selection.removeAll() }
                }
                .font(.system(size: 14, weight: .semibold))
            }
            .padding(.horizontal, 18)

            Picker("相册分类", selection: $albumFilter) {
                ForEach(LibraryAlbumFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 18)

            Text(albumHint)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18)

            if isSelecting {
                HStack {
                    Text("已选 \(selection.count) 项")
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    Button(allDisplayedAssetsSelected ? "取消全选" : "全选本分栏") {
                        if allDisplayedAssetsSelected {
                            selection.subtract(selectableDisplayedAssets.map(\.localIdentifier))
                        } else {
                            selection.formUnion(selectableDisplayedAssets.map(\.localIdentifier))
                        }
                    }
                    .font(.system(size: 13, weight: .medium))
                    .disabled(selectableDisplayedAssets.isEmpty)
                }
                .padding(.horizontal, 18)
            }

            ScrollView {
                if displayedAssets.isEmpty {
                    ContentUnavailableView(emptyTitle, systemImage: emptySymbol)
                        .frame(maxWidth: .infinity, minHeight: 280)
                        .padding(.bottom, 112)
                } else {
                    LazyVGrid(columns: columns, spacing: 2) {
                        ForEach(displayedAssets, id: \.localIdentifier) { asset in
                            Button {
                                if isSelecting {
                                    guard !asset.isHidden else { return }
                                    if selection.contains(asset.localIdentifier) {
                                        selection.remove(asset.localIdentifier)
                                    } else {
                                        selection.insert(asset.localIdentifier)
                                    }
                                } else {
                                    preview = PreviewRequest(
                                        localIdentifier: asset.localIdentifier,
                                        isLivePhoto: asset.mediaSubtypes.contains(.photoLive),
                                        isVideo: asset.mediaType == .video
                                    )
                                }
                            } label: {
                                ReviewLibraryTile(
                                    asset: asset,
                                    showsVideoBadge: albumFilter == .videos || asset.mediaType == .video,
                                    isSelected: selection.contains(asset.localIdentifier),
                                    onDelete: { pendingDeleteID = asset.localIdentifier }
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 112)
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(.top, 10)
        .onChange(of: albumFilter) { _, _ in selection.removeAll() }
        .confirmationDialog(
            "删除到照片回收站？",
            isPresented: Binding(
                get: { pendingDeleteID != nil },
                set: { if !$0 { pendingDeleteID = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                guard let id = pendingDeleteID else { return }
                pendingDeleteID = nil
                Task { await model.deleteFromLibrary(localIdentifier: id) }
            }
            Button("取消", role: .cancel) { pendingDeleteID = nil }
        } message: {
            Text("会同步移到系统「照片」的最近删除，30 天内可恢复。")
        }
        .reviewPreview(item: $preview)
    }

    private var albumHint: String {
        switch albumFilter {
        case .photos:
            "按拍摄时间从新到旧。点「选择」可多选，批量删除或加入待删除。"
        case .screenshots:
            "仅系统截图，按时间排列。点「选择」可多选，批量删除或加入待删除。"
        case .videos:
            "普通视频按时间排列。点「选择」可多选视频，批量删除或加入待删除。"
        }
    }

    private var emptyTitle: String {
        switch albumFilter {
        case .photos: "还没有照片"
        case .screenshots: "还没有截图"
        case .videos: "还没有普通视频"
        }
    }

    private var emptySymbol: String {
        switch albumFilter {
        case .photos: "photo.on.rectangle"
        case .screenshots: "camera.viewfinder"
        case .videos: "video"
        }
    }
}

private struct ReviewLibraryTile: View {
    let asset: PHAsset
    var showsVideoBadge = false
    var isSelected = false
    var onDelete: (() -> Void)?
    @StateObject private var loader = ReviewThumbnailLoader()

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                Group {
                    if let image = loader.image {
                        #if canImport(UIKit)
                        Image(uiImage: image).resizable().scaledToFill()
                        #elseif canImport(AppKit)
                        Image(nsImage: image).resizable().scaledToFill()
                        #endif
                    } else {
                        Rectangle().fill(ReviewPalette.paperShade)
                    }
                }
            }
            .clipped()
            .overlay(alignment: .topTrailing) {
                if asset.mediaSubtypes.contains(.photoLive) {
                    Image(systemName: "livephoto")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(6)
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                } else if showsVideoBadge || asset.mediaType == .video {
                    Text(formattedDuration(asset.duration))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(5)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.white)
                        .padding(6)
                }
            }
            .contentShape(Rectangle())
            .contextMenu {
                if let onDelete {
                    Button("删除到照片回收站", role: .destructive, action: onDelete)
                }
            }
            .task(id: asset.localIdentifier) {
                loader.load(
                    asset.localIdentifier,
                    targetSize: CGSize(width: 480, height: 480),
                    allowsNetworkAccess: true
                )
            }
            .onDisappear { loader.cancel() }
    }
}

private func formattedDuration(_ duration: TimeInterval) -> String {
    let total = max(0, Int(duration.rounded()))
    let minutes = total / 60
    let seconds = total % 60
    return String(format: "%d:%02d", minutes, seconds)
}

private extension View {
    @ViewBuilder
    func reviewPreview(item: Binding<PreviewRequest?>) -> some View {
        #if os(iOS)
        self.fullScreenCover(item: item) { request in
            ReviewZoomCover(
                localIdentifier: request.id,
                isLivePhoto: request.isLivePhoto,
                isVideo: request.isVideo,
                isPresented: Binding(
                    get: { item.wrappedValue != nil },
                    set: { if !$0 { item.wrappedValue = nil } }
                )
            )
        }
        #else
        self.sheet(item: item) { request in
            ReviewZoomCover(
                localIdentifier: request.id,
                isLivePhoto: request.isLivePhoto,
                isVideo: request.isVideo,
                isPresented: Binding(
                    get: { item.wrappedValue != nil },
                    set: { if !$0 { item.wrappedValue = nil } }
                )
            )
            .frame(minWidth: 720, minHeight: 520)
        }
        #endif
    }
}

private struct ReviewGroupSnapshot: Identifiable {
    let id: UUID
    let title: String
    let assets: [ReviewAssetSnapshot]
    let keeperID: String?
    let keeperLabel: String
    let reason: String
    let suggestedDeletes: Set<String>
}

private struct ReviewGroupDetailView: View {
    let group: ReviewGroupSnapshot
    let onDecision: (ReviewIntent, ReviewAssetSnapshot) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var currentIndex = 0

    private var currentAsset: ReviewAssetSnapshot? {
        guard group.assets.indices.contains(currentIndex) else { return nil }
        return group.assets[currentIndex]
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if group.assets.count > 1 {
                    HStack(alignment: .center, spacing: 8) {
                        ZoomableReviewPhoto(localIdentifier: group.assets[currentIndex].localIdentifier)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        ZoomableReviewPhoto(localIdentifier: group.assets[(currentIndex + 1) % group.assets.count].localIdentifier)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.horizontal)
                }

                if let asset = currentAsset {
                    Text("\(currentIndex + 1) / \(group.assets.count) · \(asset.creationDate?.formatted(date: .long, time: .shortened) ?? "日期未知")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("保留") { onDecision(.keep, asset) }
                            .keyboardShortcut("k")
                        Button("跳过") { onDecision(.ignore, asset) }
                            .keyboardShortcut("s")
                        Button("下一张") { advance() }
                            .keyboardShortcut(.rightArrow)
                    }
                }
            }
            .padding(.vertical)
            .navigationTitle(group.title)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .frame(minWidth: 640, minHeight: 480)
    }

    private func advance() {
        currentIndex = (currentIndex + 1) % group.assets.count
    }
}

private struct ZoomableReviewPhoto: View {
    let localIdentifier: String
    @State private var scale = 1.0
    @GestureState private var magnification = 1.0

    var body: some View {
        ReviewLargeImage(localIdentifier: localIdentifier)
            .scaleEffect(scale * magnification)
            .gesture(MagnifyGesture()
                .updating($magnification) { value, state, _ in state = value.magnification }
                .onEnded { value in scale = min(max(scale * value.magnification, 1), 5) })
            .clipped()
            .background(.black.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct ReviewZoomCover: View {
    let localIdentifier: String
    var isLivePhoto = false
    var isVideo = false
    @Binding var isPresented: Bool
    var onOpenInPhotos: () -> Void = {}
    @State private var scale = 1.0
    @GestureState private var magnification = 1.0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if isVideo {
                ReviewVideoPlayer(localIdentifier: localIdentifier)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 40)
                            .onEnded { value in
                                if value.translation.height > 80 { isPresented = false }
                            }
                    )
            } else {
                ReviewLargeImage(
                    localIdentifier: localIdentifier,
                    isLivePhoto: isLivePhoto,
                    targetSize: CGSize(width: 2200, height: 2200),
                    allowsNetworkAccess: true
                )
                .scaleEffect(scale * magnification)
                .gesture(
                    MagnifyGesture()
                        .updating($magnification) { value, state, _ in state = value.magnification }
                        .onEnded { value in scale = min(max(scale * value.magnification, 1), 5) }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 40)
                        .onEnded { value in
                            if value.translation.height > 80 { isPresented = false }
                        }
                )
                .onTapGesture { isPresented = false }
            }
            VStack {
                HStack {
                    Spacer()
                    Button("在照片 App 中查看", action: onOpenInPhotos)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white)
                    Button {
                        isPresented = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .padding(20)
                }
                Spacer()
            }
        }
        #if os(iOS)
        .statusBarHidden(true)
        #endif
    }
}

private struct ReviewVideoPlayer: View {
    let localIdentifier: String
    @StateObject private var loader = ReviewVideoLoader()

    var body: some View {
        Group {
            if let player = loader.player {
                VideoPlayer(player: player)
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .task(id: localIdentifier) {
            loader.load(localIdentifier)
        }
        .onDisappear {
            loader.cancel()
        }
    }
}

private struct UncheckedAVAsset: @unchecked Sendable {
    let asset: AVAsset
    init(_ asset: AVAsset) { self.asset = asset }
}

private final class ReviewVideoLoader: ObservableObject, @unchecked Sendable {
    @Published private(set) var player: AVPlayer?
    private var requestID: PHImageRequestID = PHInvalidImageRequestID
    private var loadingIdentifier: String?

    func load(_ identifier: String) {
        cancel()
        loadingIdentifier = identifier
        let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
        guard let asset, asset.mediaType == .video else { return }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .automatic
        let expected = identifier
        requestID = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { [weak self] avAsset, _, info in
            if (info?[PHImageCancelledKey] as? Bool) == true { return }
            guard let avAsset else { return }
            let boxed = UncheckedAVAsset(avAsset)
            DispatchQueue.main.async {
                guard self?.loadingIdentifier == expected else { return }
                let player = AVPlayer(playerItem: AVPlayerItem(asset: boxed.asset))
                self?.player = player
                player.play()
            }
        }
    }

    func cancel() {
        player?.pause()
        player = nil
        guard requestID != PHInvalidImageRequestID else { return }
        PHImageManager.default().cancelImageRequest(requestID)
        requestID = PHInvalidImageRequestID
    }
}

private struct ReviewLargeImage: View {
    let localIdentifier: String
    var isLivePhoto = false
    var targetSize: CGSize = CGSize(width: 1200, height: 1200)
    var allowsNetworkAccess = true
    @StateObject private var loader = ReviewThumbnailLoader()
    #if canImport(UIKit)
    @StateObject private var liveLoader = ReviewLivePhotoLoader()
    #endif

    var body: some View {
        Group {
            #if canImport(UIKit)
            if isLivePhoto, let photo = liveLoader.photo {
                ReviewLivePhotoDisplay(photo: photo)
            } else if let image = loader.image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ProgressView()
            }
            #elseif canImport(AppKit)
            if let image = loader.image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                ProgressView()
            }
            #endif
        }
        .task(id: "\(localIdentifier)-\(Int(targetSize.width))-\(isLivePhoto)-\(allowsNetworkAccess)") {
            loader.load(
                localIdentifier,
                targetSize: targetSize,
                allowsNetworkAccess: allowsNetworkAccess,
                highQuality: targetSize.width >= 900
            )
            #if canImport(UIKit)
            if isLivePhoto {
                liveLoader.load(localIdentifier, targetSize: targetSize, allowsNetworkAccess: allowsNetworkAccess)
            } else {
                liveLoader.cancel()
            }
            #endif
        }
        .onDisappear {
            loader.cancel()
            #if canImport(UIKit)
            liveLoader.cancel()
            #endif
        }
    }
}

#if canImport(UIKit)
private final class ReviewLivePhotoLoader: ObservableObject, @unchecked Sendable {
    @Published private(set) var photo: PHLivePhoto?
    private var requestID: PHImageRequestID = PHInvalidImageRequestID
    private var loadingIdentifier: String?

    func load(_ identifier: String, targetSize: CGSize, allowsNetworkAccess: Bool = true) {
        cancel()
        if loadingIdentifier != identifier {
            photo = nil
        }
        loadingIdentifier = identifier
        let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
        guard let asset, asset.mediaSubtypes.contains(.photoLive) else { return }
        let options = PHLivePhotoRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = allowsNetworkAccess
        let expected = identifier
        requestID = PHImageManager.default().requestLivePhoto(
            for: asset,
            targetSize: targetSize,
            contentMode: .aspectFit,
            options: options
        ) { [weak self] photo, info in
            if (info?[PHImageCancelledKey] as? Bool) == true { return }
            guard let photo else { return }
            DispatchQueue.main.async {
                guard self?.loadingIdentifier == expected else { return }
                self?.photo = photo
            }
        }
    }

    func cancel() {
        guard requestID != PHInvalidImageRequestID else { return }
        PHImageManager.default().cancelImageRequest(requestID)
        requestID = PHInvalidImageRequestID
    }
}

private struct ReviewLivePhotoDisplay: UIViewRepresentable {
    let photo: PHLivePhoto

    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFit
        return view
    }

    func updateUIView(_ view: PHLivePhotoView, context: Context) {
        view.livePhoto = photo
        view.contentMode = .scaleAspectFit
        view.startPlayback(with: .hint)
    }
}
#endif

private struct ReviewAssetRow: View {
    let asset: ReviewAssetSnapshot
    let tags: [ReviewTagSnapshot]
    let isSelected: Bool
    let isProtected: Bool
    let onSelection: () -> Void
    let onDecision: (ReviewIntent) -> Void
    let onClearDecision: () -> Void
    let onTag: (ReviewTagSnapshot, Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ReviewThumbnail(localIdentifier: asset.localIdentifier)
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text(asset.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "日期未知")
                Text("\(asset.pixelWidth) × \(asset.pixelHeight)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(asset.suggestions, id: \.reason) { suggestion in
                    Text(suggestion.reason).font(.caption2).foregroundStyle(.secondary)
                }
                if isProtected {
                    Text("受保护，默认不能进入删除确认")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                if !asset.tags.isEmpty {
                    Text(asset.tags.joined(separator: " · ")).font(.caption2).foregroundStyle(.tint)
                }
            }
            Spacer(minLength: 4)
            Menu {
                Button("标记保留") { onDecision(.keep) }
                Button(asset.decision == .favorite ? "取消收藏" : "加入 PhotoMind 收藏") {
                    if asset.decision == .favorite { onClearDecision() } else { onDecision(.favorite) }
                }
                if asset.decision == .keep || asset.decision == .favorite {
                    Button("取消保留/收藏决定") { onClearDecision() }
                }
                Menu("标签") {
                    ForEach(tags) { tag in
                        Toggle(tag.name, isOn: Binding(
                            get: { asset.tags.contains(tag.name) },
                            set: { onTag(tag, $0) }
                        ))
                    }
                    if tags.isEmpty { Text("还没有标签") }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            Button { onSelection() } label: {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
    }
}

private struct DeletionConfirmationView: View {
    @ObservedObject var model: ReviewCenterModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.selectedIdentifiers.sorted(), id: \.self) { identifier in
                    HStack(spacing: 10) {
                        ReviewThumbnail(localIdentifier: identifier)
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        Text(model.snapshot.assets.first(where: { $0.localIdentifier == identifier })?.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "照片或视频")
                    }
                }
                Section("空间估算") {
                    let estimate = model.estimate()
                    Text("共 \(model.selectedIdentifiers.count) 项")
                    Text(estimate.knownBytes > 0
                         ? "可确认的 Live Photo 配对视频：\(ByteCountFormatter.string(fromByteCount: estimate.knownBytes, countStyle: .file))"
                         : "暂不可确认照片或视频原件大小")
                    if estimate.unknownAssetCount > 0 {
                        Text("大小未知（\(estimate.unknownAssetCount) 项）")
                    }
                }
                Section {
                    Text(DeletionCopy.recentlyDeleted)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("删除前确认")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("返回") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.isDeleting ? "正在删除…" : "确认删除") {
                        Task { await model.confirmDeletion() }
                    }
                    .disabled(model.isDeleting || model.selectedIdentifiers.isEmpty)
                }
            }
        }
        .frame(minWidth: 360, minHeight: 480)
    }
}

private struct ReviewSettingsView: View {
    @ObservedObject var model: ReviewCenterModel
    @Environment(\.dismiss) private var dismiss
    @State private var newTagName = ""
    @State private var showingClearConfirmation = false
    @State private var showingResetConfirmation = false
    @State private var includesCaptureQuality = true
    @State private var deferredConfirmationIDs: Set<String> = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    settingsBlock(title: "扫描") {
                        Toggle("包含拍摄质量扫描", isOn: $includesCaptureQuality)
                            .font(.system(size: 14, weight: .medium))
                        Button("开始完整扫描") {
                            model.startConfiguredFullLibraryScan(includeCaptureQuality: includesCaptureQuality)
                            dismiss()
                        }
                        .font(.system(size: 15, weight: .medium))
                        .disabled(model.isScanRunning || model.isDeleting)
                        Button("仅检查拍摄质量") {
                            model.startCaptureQualityScan()
                            dismiss()
                        }
                        .font(.system(size: 15, weight: .medium))
                        .disabled(model.isScanRunning || model.isDeleting)
                        Text("扫描会在后台进行，你可以切换三栏，进度显示在顶部。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    settingsBlock(title: "图库说明") {
                        Text(PhotoAccessCopy.livePhotoNote)
                            .font(.system(size: 14))
                        Text("连拍可在「连拍优选」中按组审核。识别出的文档归入「文档整理」。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    settingsBlock(title: "用户标签") {
                        HStack(spacing: 10) {
                            TextField("新标签名称", text: $newTagName)
                                .textFieldStyle(.plain)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(ReviewPalette.paperShade, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            Button("添加") {
                                model.createTag(newTagName)
                                newTagName = ""
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(ReviewPalette.ink)
                            .disabled(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        ForEach(model.snapshot.tags) { tag in
                            HStack {
                                Text(tag.name)
                                    .foregroundStyle(ReviewPalette.ink)
                                Spacer()
                                Button("删除", role: .destructive) { model.deleteTag(tag) }
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .padding(.vertical, 4)
                        }
                        Text("删除标签只移除标签及其关联，不会删除照片。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    settingsBlock(title: "跨设备同步") {
                        Text("同步收藏、标签、决定和组审核结果。不同步照片、缩略图和人脸数据。")
                            .font(.system(size: 14))
                        if let message = model.syncAvailabilityMessage {
                            Text(message).font(.caption).foregroundStyle(.secondary)
                        } else {
                            let visible = model.pendingConfirmations.filter { !deferredConfirmationIDs.contains($0.id) }
                            if visible.isEmpty {
                                Text(model.pendingConfirmations.isEmpty
                                      ? "同步已启用，当前没有待确认匹配。"
                                      : "其余匹配已延后，关闭设置后再打开可继续确认。")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("待确认的匹配（\(visible.count)）")
                                    .font(.system(size: 14, weight: .medium))
                                ForEach(visible) { item in
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("\(item.intentSummary) · \(item.candidateLocalIdentifiers.count) 个候选")
                                        ForEach(item.candidateLocalIdentifiers, id: \.self) { identifier in
                                            HStack {
                                                ReviewThumbnail(localIdentifier: identifier, allowsNetworkAccess: false)
                                                    .frame(width: 48, height: 48).clipped()
                                                Button("就是这张") { model.confirmIdentity(item, localIdentifier: identifier) }
                                            }
                                        }
                                        HStack(spacing: 12) {
                                            Button("稍后") { deferredConfirmationIDs.insert(item.id) }
                                                .font(.system(size: 13, weight: .medium))
                                            Button("都不是", role: .destructive) { model.skipIdentity(item) }
                                        }
                                        Text("点「稍后」仅暂时收起，不会跳过同步项。")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 6)
                                }
                            }
                        }
                    }
                    settingsBlock(title: "分析数据") {
                        Button("清空扫描结果和系统建议", role: .destructive) { showingClearConfirmation = true }
                            .font(.system(size: 15, weight: .medium))
                            .disabled(model.isScanRunning || model.isDeleting)
                        Text("这会保留你的保留、收藏、忽略和标签。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    settingsBlock(title: "重新开始") {
                        Button("清空全部 PhotoMind 记录", role: .destructive) { showingResetConfirmation = true }
                            .font(.system(size: 15, weight: .medium))
                            .disabled(model.isScanRunning || model.isDeleting)
                        Text("清除扫描结果、审核决定、标签和本机分析数据。不会删除照片 App 里的照片。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(20)
            }
            .background(ReviewPalette.paper.ignoresSafeArea())
            .navigationTitle("标签与设置")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ReviewPalette.ink)
                }
            }
            .confirmationDialog("清空分析和建议？", isPresented: $showingClearConfirmation, titleVisibility: .visible) {
                Button("清空分析", role: .destructive) { model.clearAnalysis() }
            } message: {
                Text("用户决定、收藏和标签会保留。")
            }
            .confirmationDialog("清空全部 PhotoMind 记录？", isPresented: $showingResetConfirmation, titleVisibility: .visible) {
                Button("清空全部记录", role: .destructive) {
                    model.clearAllLocalData()
                    dismiss()
                }
            } message: {
                Text("扫描记录、保留与收藏决定、标签和本机分析数据都会清除。照片 App 里的照片不会删除。")
            }
        }
        .frame(minWidth: 360, minHeight: 420)
    }

    private func settingsBlock<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(ReviewPalette.ink.opacity(0.08), lineWidth: 1)
            }
        }
    }
}

private struct ReviewThumbnail: View {
    let localIdentifier: String
    var allowsNetworkAccess = true
    var targetSize: CGSize = CGSize(width: 360, height: 360)
    @StateObject private var loader = ReviewThumbnailLoader()

    var body: some View {
        Group {
            if let image = loader.image {
                #if canImport(UIKit)
                Image(uiImage: image).resizable().scaledToFill()
                #elseif canImport(AppKit)
                Image(nsImage: image).resizable().scaledToFill()
                #endif
            } else {
                Image(systemName: "photo").foregroundStyle(.tertiary)
            }
        }
        .background(.quaternary)
        .task(id: "\(localIdentifier)-\(Int(targetSize.width))") {
            loader.load(localIdentifier, targetSize: targetSize, allowsNetworkAccess: allowsNetworkAccess)
        }
        .onDisappear { loader.cancel() }
    }
}

private final class ReviewThumbnailLoader: ObservableObject, @unchecked Sendable {
    @Published private(set) var image: LibraryPlatformImage?
    private var requestID: PHImageRequestID = PHInvalidImageRequestID
    private var loadingIdentifier: String?

    func load(
        _ identifier: String,
        targetSize: CGSize,
        allowsNetworkAccess: Bool = true,
        highQuality: Bool = false
    ) {
        cancel()
        // Always drop the previous bitmap so Mac/iOS never keep showing the last asset.
        image = nil
        loadingIdentifier = identifier
        let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
        guard let asset else { return }
        let options = PHImageRequestOptions()
        options.deliveryMode = highQuality ? .highQualityFormat : .opportunistic
        options.resizeMode = highQuality ? .exact : .fast
        options.isNetworkAccessAllowed = allowsNetworkAccess
        options.isSynchronous = false
        let expected = identifier
        requestID = PHImageManager.default().requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: highQuality ? .aspectFit : .aspectFill,
            options: options
        ) { [weak self] image, info in
            guard let image else { return }
            let cancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
            guard !cancelled else { return }
            DispatchQueue.main.async {
                guard self?.loadingIdentifier == expected else { return }
                self?.image = image
            }
        }
    }

    func cancel() {
        guard requestID != PHInvalidImageRequestID else { return }
        PHImageManager.default().cancelImageRequest(requestID)
        requestID = PHInvalidImageRequestID
    }
}
