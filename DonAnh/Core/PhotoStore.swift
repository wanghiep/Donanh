import Photos
import SwiftUI
import UIKit

struct PhotoItem: Identifiable {
    let id: String
    let asset: PHAsset
    let bytes: Int64
    var isKeeper: Bool
    var isIdentical: Bool
    var canDelete: Bool

    /// App có đề xuất xóa ảnh này không. Không bao giờ đề xuất xóa ảnh Yêu thích.
    var isSuggested: Bool { !isKeeper && canDelete && !asset.isFavorite }
}

struct PhotoGroup: Identifiable {
    let id: String
    var items: [PhotoItem]
    /// true: mọi ảnh trong nhóm gần như y hệt nhau.
    var isIdentical: Bool
}

enum GroupFilter: String, CaseIterable, Identifiable {
    case all, identical, similar
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Tất cả"
        case .identical: return "Giống nhau"
        case .similar: return "Gần giống"
        }
    }
}

@MainActor
final class PhotoStore: ObservableObject {
    enum Phase: Equatable {
        case start
        case denied
        case scanning(done: Int, total: Int)
        case grouping
        case results
    }

    @Published var phase: Phase = .start
    @Published var groups: [PhotoGroup] = []
    @Published var selected: Set<String> = []
    @Published var filter: GroupFilter = .all
    @Published var sensitivity: Sensitivity = .medium
    @Published var isLimitedAccess = false
    @Published var unreadableCount = 0
    @Published var message: String?
    @Published var isDeleting = false

    private var library: [(asset: PHAsset, analysis: PhotoAnalysis)] = []
    private var byteCache: [String: Int64] = [:]
    private var scanTask: Task<Void, Never>?
    private let ignoredKey = "ignoredGroups"

    // MARK: Số liệu cho giao diện

    var visibleGroups: [PhotoGroup] {
        switch filter {
        case .all: return groups
        case .identical: return groups.filter { $0.isIdentical }
        case .similar: return groups.filter { !$0.isIdentical }
        }
    }

    var selectedItems: [PhotoItem] {
        groups.flatMap { $0.items }.filter { selected.contains($0.id) }
    }

    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.bytes } }

    var suggestedBytes: Int64 {
        groups.flatMap { $0.items }.filter { $0.isSuggested }.reduce(0) { $0 + $1.bytes }
    }

    /// Số nhóm mà người dùng đã chọn xóa hết, không giữ lại ảnh nào.
    var fullySelectedGroupCount: Int {
        groups.filter { group in group.items.allSatisfy { selected.contains($0.id) } }.count
    }

    // MARK: Quét

    func startScan() {
        guard scanTask == nil else { return }
        message = nil
        scanTask = Task {
            await scan()
            scanTask = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    func cancelScan() {
        scanTask?.cancel()
    }

    private func scan() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            phase = .denied
            return
        }
        isLimitedAccess = status == .limited
        UIApplication.shared.isIdleTimerDisabled = true
        groups = []
        selected = []
        library = []
        byteCache = [:]
        unreadableCount = 0

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.includeAssetSourceTypes = [.typeUserLibrary]
        let fetched = PHAsset.fetchAssets(with: .image, options: options)
        var assets: [PHAsset] = []
        assets.reserveCapacity(fetched.count)
        for index in 0..<fetched.count { assets.append(fetched.object(at: index)) }

        phase = .scanning(done: 0, total: assets.count)
        var analyses = [PhotoAnalysis?](repeating: nil, count: assets.count)

        await withTaskGroup(of: (Int, PhotoAnalysis?).self) { group in
            var next = 0
            var done = 0
            func addNext() {
                guard next < assets.count, !Task.isCancelled else { return }
                let index = next
                let asset = assets[index]
                next += 1
                group.addTask { (index, await PhotoAnalyzer.analyze(asset)) }
            }
            for _ in 0..<4 { addNext() }
            while let (index, analysis) = await group.next() {
                analyses[index] = analysis
                done += 1
                if done % 20 == 0 || done == assets.count {
                    phase = .scanning(done: done, total: assets.count)
                }
                addNext()
            }
        }

        if Task.isCancelled {
            phase = .start
            return
        }

        // Mọi vector phải cùng số chiều thì mới so sánh được.
        let dimension = analyses.compactMap { $0?.vector.count }.first ?? 0
        for (asset, analysis) in zip(assets, analyses) {
            if let analysis, analysis.vector.count == dimension {
                library.append((asset, analysis))
            }
        }
        unreadableCount = assets.count - library.count
        await regroup()
    }

    /// Gom nhóm lại, ví dụ sau khi đổi độ nhạy. Không cần quét lại ảnh.
    func regroup() async {
        phase = .grouping
        let entries = library
        let sensitivity = self.sensitivity
        let ignored = ignoredGroups()
        let knownBytes = byteCache

        let output = await Task.detached(priority: .userInitiated) { () -> ([PhotoGroup], [String: Int64]) in
            let dimension = entries.first?.analysis.vector.count ?? 0
            var vectors: [Float] = []
            vectors.reserveCapacity(entries.count * dimension)
            for entry in entries { vectors.append(contentsOf: entry.analysis.vector) }

            let clusters = SimilarityEngine.clusters(features: entries.map { $0.analysis.features },
                                                     vectors: vectors, dimension: dimension,
                                                     sensitivity: sensitivity)
            var bytes = knownBytes
            var groups: [PhotoGroup] = []
            for cluster in clusters {
                func makeItem(_ index: Int, isKeeper: Bool, isIdentical: Bool) -> PhotoItem {
                    let asset = entries[index].asset
                    let id = asset.localIdentifier
                    let size = bytes[id] ?? PhotoStore.fileSize(asset)
                    bytes[id] = size
                    return PhotoItem(id: id, asset: asset, bytes: size, isKeeper: isKeeper,
                                     isIdentical: isIdentical, canDelete: asset.canPerform(.delete))
                }
                var items = [makeItem(cluster.keeper, isKeeper: true, isIdentical: true)]
                for member in cluster.others {
                    items.append(makeItem(member.index, isKeeper: false, isIdentical: member.isIdentical))
                }
                let ids = Set(items.map { $0.id })
                if ignored.contains(where: { ids.isSubset(of: $0) }) { continue }
                groups.append(PhotoGroup(id: items[0].id, items: items,
                                         isIdentical: items.allSatisfy { $0.isIdentical }))
            }
            // Nhóm tiết kiệm được nhiều dung lượng nhất lên đầu.
            func saving(_ group: PhotoGroup) -> Int64 {
                group.items.filter { $0.isSuggested }.reduce(0) { $0 + $1.bytes }
            }
            groups.sort { saving($0) > saving($1) }
            return (groups, bytes)
        }.value

        groups = output.0
        byteCache = output.1
        // Chỉ tự tick sẵn ảnh gần như y hệt. Ảnh gần giống để người dùng tự duyệt.
        selected = Set(groups.flatMap { $0.items }.filter { $0.isSuggested && $0.isIdentical }.map { $0.id })
        phase = .results
    }

    // MARK: Chọn ảnh

    func toggle(_ item: PhotoItem) {
        guard item.canDelete else { return }
        if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
    }

    func hasAppliedSuggestion(_ group: PhotoGroup) -> Bool {
        let suggested = group.items.filter { $0.isSuggested }
        return !suggested.isEmpty && suggested.allSatisfy { selected.contains($0.id) }
    }

    func applySuggestion(_ group: PhotoGroup) {
        clearSelection(group)
        for item in group.items where item.isSuggested { selected.insert(item.id) }
    }

    func clearSelection(_ group: PhotoGroup) {
        for item in group.items { selected.remove(item.id) }
    }

    func applyAllVisibleSuggestions() {
        visibleGroups.forEach { applySuggestion($0) }
    }

    func clearAll() {
        selected = []
    }

    /// "Giữ tất cả": ẩn nhóm này, kể cả ở các lần quét sau.
    func ignore(_ group: PhotoGroup) {
        clearSelection(group)
        groups.removeAll { $0.id == group.id }
        var stored = UserDefaults.standard.array(forKey: ignoredKey) as? [[String]] ?? []
        stored.append(group.items.map { $0.id })
        UserDefaults.standard.set(stored, forKey: ignoredKey)
    }

    private func ignoredGroups() -> [Set<String>] {
        let stored = UserDefaults.standard.array(forKey: ignoredKey) as? [[String]] ?? []
        return stored.map { Set($0) }
    }

    // MARK: Xóa

    /// iOS luôn hiện thêm một hộp thoại xác nhận của hệ thống trước khi xóa thật.
    /// Trả về true nếu đã xóa.
    func deleteSelected() async -> Bool {
        let items = selectedItems
        guard !items.isEmpty, !isDeleting else { return false }
        isDeleting = true
        defer { isDeleting = false }

        let ids = items.map { $0.id }
        let bytes = items.reduce(0) { $0 + $1.bytes }
        do {
            try await PhotoStore.deleteFromLibrary(ids)
        } catch {
            // Người dùng bấm "Không cho phép" trên hộp thoại của iOS thì cũng vào đây.
            message = "Chưa xóa ảnh nào."
            return false
        }
        removeFromResults(Set(ids))
        message = "Đã chuyển \(ids.count) ảnh (khoảng \(bytes.sizeText)) vào \"Đã xóa gần đây\". "
            + "Để máy trống thật sự: mở app Ảnh, vào Đã xóa gần đây rồi chọn Xóa tất cả."
        return true
    }

    /// Tách khỏi main actor vì iOS chạy khối performChanges trên luồng riêng.
    private nonisolated static func deleteFromLibrary(_ ids: [String]) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            PHAssetChangeRequest.deleteAssets(assets)
        }
    }

    private func removeFromResults(_ ids: Set<String>) {
        selected.subtract(ids)
        library.removeAll { ids.contains($0.asset.localIdentifier) }
        groups = groups.compactMap { group in
            var group = group
            group.items.removeAll { ids.contains($0.id) }
            guard group.items.count > 1 else { return nil }
            if !group.items.contains(where: { $0.isKeeper }) {
                group.items[0].isKeeper = true
                // Ảnh so sánh gốc không còn, nên không khẳng định "y hệt" nữa.
                for index in group.items.indices { group.items[index].isIdentical = false }
                group.isIdentical = false
                selected.remove(group.items[0].id)
            }
            return group
        }
    }

    /// Tổng dung lượng gốc của ảnh, gồm cả phần video của Live Photo.
    nonisolated static func fileSize(_ asset: PHAsset) -> Int64 {
        PHAssetResource.assetResources(for: asset).reduce(Int64(0)) { total, resource in
            guard resource.responds(to: NSSelectorFromString("fileSize")),
                  let size = resource.value(forKey: "fileSize") as? NSNumber else { return total }
            return total + size.int64Value
        }
    }
}

extension Int64 {
    var sizeText: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}
