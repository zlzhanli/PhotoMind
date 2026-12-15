#if os(macOS)
import AppKit
import AVKit
import CryptoKit
import Foundation
import ImageIO
import PhotoLibraryKit
import SwiftData
import SwiftUI

private struct FolderSource: Codable, Identifiable, Sendable {
    let id: UUID
    let displayName: String
    let bookmark: Data
}

private enum FolderSourceError: LocalizedError {
    case staleBookmark(String)
    case accessDenied(String)

    var errorDescription: String? {
        switch self {
        case .staleBookmark(let name): "“\(name)”的文件夹授权已失效，请重新添加。"
        case .accessDenied(let name): "无法读取“\(name)”文件夹。"
        }
    }
}

private enum FolderMediaKind: Equatable, Sendable {
    case image
    case video
}

private struct FolderMediaItem: Identifiable, @unchecked Sendable {
    let id: String
    let sourceID: UUID
    let displayName: String
    let url: URL
    let kind: FolderMediaKind
    let mediaKindRaw: String
    let fileSize: Int64
    let modifiedAt: Date?
    let image: NSImage?
    let exactHash: String?
    let visualMetrics: VisualMetrics?
    let isDocument: Bool
    let pixelWidth: Int
    let pixelHeight: Int
}

@MainActor
private final class FolderSourceStore: ObservableObject {
    @Published private(set) var sources: [FolderSource] = []
    @Published private(set) var items: [FolderMediaItem] = []
    @Published var previewItem: FolderMediaItem?
    @Published var message = ""
    @Published var isScanning = false
    @Published var selectedItemIDs = Set<String>()

    private let defaults: UserDefaults
    private let storageKey = "PhotoMind.folderSources"
    private let context: ModelContext
    private var previewAccessRoot: URL?
    private var scanTask: Task<Void, Never>?

    init(context: ModelContext, defaults: UserDefaults = .standard) {
        self.context = context
        self.defaults = defaults
        sources = (try? defaults.data(forKey: storageKey).flatMap {
            try JSONDecoder().decode([FolderSource].self, from: $0)
        }) ?? []
    }

    func addSource() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "添加文件夹"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let bookmark = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            let standardized = url.standardizedFileURL.path
            if let existing = sources.first(where: {
                (try? resolve($0).standardizedFileURL.path) == standardized
            }) {
                scan(existing)
                return
            }
            sources.append(FolderSource(id: UUID(), displayName: url.lastPathComponent, bookmark: bookmark))
            try persistSources()
            scan(sources[sources.count - 1])
        } catch {
            message = "添加文件夹失败：\(error.localizedDescription)"
        }
    }

    func removeSource(_ source: FolderSource) {
        if previewItem?.sourceID == source.id { closePreview() }
        sources.removeAll { $0.id == source.id }
        items.removeAll { $0.id.hasPrefix("folder:\(source.id.uuidString):") }
        try? persistSources()
    }

    func scan(_ source: FolderSource) {
        guard !isScanning else { return }
        isScanning = true
        message = "正在扫描“\(source.displayName)”…"
        scanTask?.cancel()
        scanTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let result = try Self.scanSource(source)
                try Task.checkCancellation()
                await MainActor.run {
                    guard let self else { return }
                    self.persistMetadata(for: result.items)
                    self.items.removeAll { $0.id.hasPrefix("folder:\(source.id.uuidString):") }
                    self.items.append(contentsOf: result.items)
                    self.isScanning = false
                    let skipNote = result.skippedCount == 0 ? "" : "，跳过 \(result.skippedCount) 项无法读取的文件"
                    self.message = "已扫描 \(result.items.count) 项\(skipNote)。图片参与本地分析，视频仅用于预览和手动整理。"
                }
            } catch is CancellationError {
                await MainActor.run {
                    self?.isScanning = false
                    self?.message = "扫描已取消。"
                }
            } catch {
                await MainActor.run {
                    self?.isScanning = false
                    self?.message = error.localizedDescription
                }
            }
        }
    }

    func openPreview(_ item: FolderMediaItem) {
        do {
            closePreview()
            guard let source = sources.first(where: { $0.id == item.sourceID }) else { return }
            let root = try resolve(source)
            guard root.startAccessingSecurityScopedResource() else { throw FolderSourceError.accessDenied(source.displayName) }
            previewAccessRoot = root
            previewItem = item
        } catch {
            message = "无法预览文件：\(error.localizedDescription)"
        }
    }

    func closePreview() {
        previewAccessRoot?.stopAccessingSecurityScopedResource()
        previewAccessRoot = nil
        previewItem = nil
    }

    func trashSelected() {
        let selected = items.filter { selectedItemIDs.contains($0.id) }
        guard !selected.isEmpty else { return }
        var trashed = 0
        var failures: [String] = []
        for item in selected {
            do {
                guard let source = sources.first(where: { $0.id == item.sourceID }) else { continue }
                let root = try resolve(source)
                guard root.startAccessingSecurityScopedResource() else { throw FolderSourceError.accessDenied(source.displayName) }
                defer { root.stopAccessingSecurityScopedResource() }
                var resultingURL: NSURL?
                try FileManager.default.trashItem(at: item.url, resultingItemURL: &resultingURL)
                items.removeAll { $0.id == item.id }
                selectedItemIDs.remove(item.id)
                removeMetadata(localIdentifier: item.id)
                trashed += 1
            } catch {
                failures.append(item.displayName)
            }
        }
        if failures.isEmpty {
            message = "已将 \(trashed) 个文件移到系统废纸篓。"
        } else {
            message = "已移到废纸篓 \(trashed) 个；失败 \(failures.count) 个仍保留在列表中。"
        }
    }

    private func persistSources() throws {
        defaults.set(try JSONEncoder().encode(sources), forKey: storageKey)
    }

    private func removeMetadata(localIdentifier: String) {
        do {
            let identifier = localIdentifier
            let records = try context.fetch(FetchDescriptor<PhotoAssetRecord>(predicate: #Predicate { $0.localIdentifier == identifier }))
            for record in records {
                let assetID = record.id
                for suggestion in try context.fetch(FetchDescriptor<SuggestionRecord>(predicate: #Predicate { $0.assetID == assetID })) {
                    context.delete(suggestion)
                }
                for decision in try context.fetch(FetchDescriptor<DecisionRecord>(predicate: #Predicate { $0.assetID == assetID })) {
                    context.delete(decision)
                }
                context.delete(record)
            }
            try context.save()
        } catch {
            message = "文件已进废纸篓，但本机索引未能清除：\(error.localizedDescription)"
        }
    }

    private func persistMetadata(for items: [FolderMediaItem]) {
        do {
            for item in items {
                let lane = item.isDocument ? CleanupLane.documents : .library
                let localIdentifier = item.id
                let existing = try context.fetch(FetchDescriptor<PhotoAssetRecord>(predicate: #Predicate { $0.localIdentifier == localIdentifier })).first
                let record = existing ?? PhotoAssetRecord(
                    localIdentifier: item.id,
                    sourceModificationDate: item.modifiedAt,
                    pixelWidth: item.pixelWidth,
                    pixelHeight: item.pixelHeight,
                    mediaKindRaw: item.mediaKindRaw,
                    cleanupLaneRaw: lane.rawValue,
                    exactHash: item.exactHash ?? ""
                )
                if existing == nil { context.insert(record) }
                record.sourceModificationDate = item.modifiedAt
                record.pixelWidth = item.pixelWidth
                record.pixelHeight = item.pixelHeight
                record.mediaKindRaw = item.mediaKindRaw
                record.cleanupLaneRaw = lane.rawValue
                record.exactHash = item.exactHash ?? ""
                record.exactHashVersion = item.exactHash == nil ? 0 : 1
                record.sharpnessScore = item.visualMetrics?.sharpness
                record.qualityScore = item.visualMetrics?.qualityScore
                if item.isDocument {
                    let assetID = record.id
                    let suggestionKind = SuggestionKind.documentOrganization.rawValue
                    let existingSuggestions = try context.fetch(FetchDescriptor<SuggestionRecord>(predicate: #Predicate {
                        $0.assetID == assetID && $0.kindRaw == suggestionKind
                    }))
                    if existingSuggestions.isEmpty {
                        context.insert(SuggestionRecord(
                            assetID: record.id,
                            kindRaw: suggestionKind,
                            reason: "文档或白底文字页，已放入文档整理",
                            confidence: 0.9,
                            analysisVersion: 1
                        ))
                    }
                } else {
                    let assetID = record.id
                    let suggestionKind = SuggestionKind.documentOrganization.rawValue
                    for suggestion in try context.fetch(FetchDescriptor<SuggestionRecord>(predicate: #Predicate {
                        $0.assetID == assetID && $0.kindRaw == suggestionKind
                    })) {
                        context.delete(suggestion)
                    }
                }
            }
            try context.save()
        } catch {
            message = "已完成扫描，但写入本机索引失败：\(error.localizedDescription)"
        }
    }

    private func resolve(_ source: FolderSource) throws -> URL {
        var stale = false
        let url = try URL(resolvingBookmarkData: source.bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale {
            // Refresh bookmark in place so sourceID (and folder: identities) stay stable.
            if let index = sources.firstIndex(where: { $0.id == source.id }),
               let refreshed = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
                sources[index] = FolderSource(id: source.id, displayName: source.displayName, bookmark: refreshed)
                try? persistSources()
            } else {
                throw FolderSourceError.staleBookmark(source.displayName)
            }
        }
        return url
    }

    private struct ScanOutcome: Sendable {
        var items: [FolderMediaItem]
        var skippedCount: Int
    }

    private nonisolated static func scanSource(_ source: FolderSource) throws -> ScanOutcome {
        var stale = false
        let root = try URL(resolvingBookmarkData: source.bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
        // Stale during background scan: still try to read; UI resolve() refreshes bookmark later.
        guard root.startAccessingSecurityScopedResource() else { throw FolderSourceError.accessDenied(source.displayName) }
        defer { root.stopAccessingSecurityScopedResource() }

        let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "tif", "tiff", "webp", "dng", "arw", "cr2", "cr3", "nef", "raf", "orf", "rw2"]
        let rawExtensions: Set<String> = ["dng", "arw", "cr2", "cr3", "nef", "raf", "orf", "rw2"]
        let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]
        let keys: [URLResourceKey] = [.isRegularFileKey, .isHiddenKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return ScanOutcome(items: [], skippedCount: 0)
        }
        var results: [FolderMediaItem] = []
        var skipped = 0
        let rootComponents = root.standardizedFileURL.pathComponents
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let values: URLResourceValues
            do {
                values = try url.resourceValues(forKeys: Set(keys))
            } catch {
                skipped += 1
                continue
            }
            guard values.isRegularFile == true, values.isHidden != true else { continue }
            let ext = url.pathExtension.lowercased()
            let kind: FolderMediaKind
            if imageExtensions.contains(ext) { kind = .image }
            else if videoExtensions.contains(ext) { kind = .video }
            else { continue }
            let fileComponents = url.standardizedFileURL.pathComponents
            guard fileComponents.starts(with: rootComponents) else {
                skipped += 1
                continue
            }
            let relativePath = fileComponents.dropFirst(rootComponents.count).joined(separator: "/")
            let identifier = "folder:\(source.id.uuidString):\(relativePath)"
            let size = Int64(values.fileSize ?? 0)
            let hash = kind == .image ? Self.hashFile(url) : nil
            let image = kind == .image ? Self.thumbnail(url, maxPixelSize: 160) : nil
            let metrics = image.flatMap(Self.visualMetrics)
            let isDocument = image.map(Self.isDocument) ?? false
            let pixelWidth = image.map { Int($0.size.width) } ?? 0
            let pixelHeight = image.map { Int($0.size.height) } ?? 0
            let mediaKindRaw: String
            if kind == .video { mediaKindRaw = "video" }
            else if rawExtensions.contains(ext) { mediaKindRaw = AnalyzableKind.raw.rawValue }
            else if ext == "gif" { mediaKindRaw = AnalyzableKind.animation.rawValue }
            else { mediaKindRaw = AnalyzableKind.still.rawValue }
            results.append(FolderMediaItem(
                id: identifier,
                sourceID: source.id,
                displayName: relativePath,
                url: url,
                kind: kind,
                mediaKindRaw: mediaKindRaw,
                fileSize: size,
                modifiedAt: values.contentModificationDate,
                image: image,
                exactHash: hash,
                visualMetrics: metrics,
                isDocument: isDocument,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight
            ))
        }
        return ScanOutcome(
            items: results.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending },
            skippedCount: skipped
        )
    }

    private nonisolated static func hashFile(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try? handle.read(upToCount: 1024 * 1024), !data.isEmpty { hasher.update(data: data) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func thumbnail(_ url: URL, maxPixelSize: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    private nonisolated static func visualMetrics(_ image: NSImage) -> VisualMetrics? {
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        guard let pixels = grayscalePixels(cgImage) else { return nil }
        return VisualMetricsAnalyzer.analyze(grayscale: pixels.bytes, width: pixels.width, height: pixels.height)
    }

    private nonisolated static func isDocument(_ image: NSImage) -> Bool {
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return false }
        let signals = SceneSignalCollector.collect(image: cgImage, orientation: .up, isPortrait: false)
        guard let pixels = grayscalePixels(cgImage) else { return false }
        let brightShare = Double(pixels.bytes.filter { $0 >= 247 }.count) / Double(pixels.bytes.count)
        let mean = Double(pixels.bytes.reduce(0) { Int($0) + Int($1) }) / Double(max(pixels.bytes.count, 1))
        let scene = signals.makeSceneSignals(fullFrameMean: mean, subjectMean: mean)
        let darkShare = Double(pixels.bytes.filter { $0 <= 8 }.count) / Double(max(pixels.bytes.count, 1))
        return shouldPromoteToDocumentsLane(
            classifiedLane: .library,
            labels: scene.labels,
            textCoverage: scene.textCoverage,
            brightClipping: brightShare,
            fullFrameMean: mean,
            hasFace: signals.hasFace,
            aestheticsIsUtility: scene.aesthetics?.isUtility,
            darkClipping: darkShare
        )
    }

    private nonisolated static func grayscalePixels(_ image: CGImage) -> (bytes: [UInt8], width: Int, height: Int)? {
        let width = image.width
        let height = image.height
        guard width >= 8, height >= 8 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height)
        let rendered = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return rendered ? (bytes, width, height) : nil
    }
}

struct FolderSourcesView: View {
    @StateObject private var store: FolderSourceStore
    @State private var showingTrashConfirmation = false
    @Environment(\.dismiss) private var dismiss

    init(context: ModelContext) {
        _store = StateObject(wrappedValue: FolderSourceStore(context: context))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Mac 文件夹").font(.title2.weight(.semibold))
                    Spacer()
                    Button("添加文件夹…", systemImage: "folder.badge.plus", action: store.addSource)
                }
                if !store.sources.isEmpty {
                    HStack {
                        ForEach(store.sources) { source in
                            Button("扫描「\(source.displayName)」", systemImage: "folder") { store.scan(source) }
                                .buttonStyle(.bordered)
                                .contextMenu { Button("移除此文件夹", role: .destructive) { store.removeSource(source) } }
                        }
                    }
                }
                if store.isScanning { ProgressView(store.message) }
                else if !store.message.isEmpty { Text(store.message).font(.caption).foregroundStyle(.secondary) }
                List(store.items) { item in
                    HStack(spacing: 12) {
                        if let image = item.image { Image(nsImage: image).resizable().scaledToFill().frame(width: 72, height: 54).clipped().cornerRadius(7) }
                        else { Image(systemName: "video").frame(width: 72, height: 54).background(.quaternary).cornerRadius(7) }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.displayName).lineLimit(1)
                            Text(item.kind == .video ? "视频 · 仅手动整理" : item.image == nil ? "本机预览不可用，已跳过分析" : item.isDocument ? "文档整理" : item.mediaKindRaw == AnalyzableKind.raw.rawValue ? "RAW · 已分析" : item.mediaKindRaw == AnalyzableKind.animation.rawValue ? "动图 · 代表帧已分析" : "图片 · 已分析")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("预览") { store.openPreview(item) }
                        Toggle("待删除", isOn: Binding(
                            get: { store.selectedItemIDs.contains(item.id) },
                            set: { selected in
                                if selected { store.selectedItemIDs.insert(item.id) }
                                else { store.selectedItemIDs.remove(item.id) }
                            }
                        )).toggleStyle(.checkbox).labelsHidden()
                    }
                }
                Button("移到废纸篓…", role: .destructive) { showingTrashConfirmation = true }
                    .disabled(store.selectedItemIDs.isEmpty)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(20)
            .frame(minWidth: 720, minHeight: 520)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .confirmationDialog("将所选文件移到系统废纸篓？", isPresented: $showingTrashConfirmation, titleVisibility: .visible) {
                Button("移到废纸篓", role: .destructive, action: store.trashSelected)
                Button("取消", role: .cancel) {}
            } message: {
                Text("操作失败的文件会保留在列表中。")
            }
            .sheet(item: $store.previewItem, onDismiss: store.closePreview) { item in
                FolderMediaPreview(item: item)
            }
        }
    }
}

private struct FolderMediaPreview: View {
    let item: FolderMediaItem
    @State private var videoPlayer: AVPlayer?

    var body: some View {
        Group {
            if item.kind == .video {
                if let videoPlayer {
                    VideoPlayer(player: videoPlayer)
                } else {
                    ProgressView()
                }
            } else if let image = item.image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                ContentUnavailableView("无法读取本机预览", systemImage: "photo")
            }
        }
        .frame(minWidth: 640, minHeight: 420)
        .padding(18)
        .onAppear {
            if item.kind == .video {
                videoPlayer = AVPlayer(url: item.url)
            }
        }
        .onDisappear {
            videoPlayer?.pause()
            videoPlayer = nil
        }
    }
}
#endif
