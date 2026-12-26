import SwiftUI

/// Xem ảnh lớn, vuốt ngang để so sánh các ảnh trong nhóm.
struct ViewerView: View {
    @EnvironmentObject private var store: PhotoStore
    @Environment(\.dismiss) private var dismiss
    let target: ViewerTarget
    @State private var currentID: String

    init(target: ViewerTarget) {
        self.target = target
        _currentID = State(initialValue: target.itemID)
    }

    private var items: [PhotoItem] {
        store.groups.first { $0.id == target.groupID }?.items ?? []
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                TabView(selection: $currentID) {
                    ForEach(items) { item in
                        AssetImage(asset: item.asset, pixelSize: 1600, fills: false)
                            .tag(item.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                if let item = items.first(where: { $0.id == currentID }) {
                    details(item)
                }
            }
            .navigationTitle(positionText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
        }
    }

    private var positionText: String {
        let index = items.firstIndex { $0.id == currentID } ?? 0
        return "Ảnh \(index + 1) / \(items.count)"
    }

    private func details(_ item: PhotoItem) -> some View {
        let isSelected = store.selected.contains(item.id)
        return VStack(spacing: 10) {
            if item.isKeeper {
                Label("Nên giữ: điểm chất lượng cao nhất nhóm", systemImage: "star.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(.green)
            }
            Text(infoText(item))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if item.canDelete {
                Button {
                    store.toggle(item)
                } label: {
                    Text(isSelected ? "Bỏ chọn, giữ ảnh này" : "Chọn để xóa")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(isSelected ? Color.gray : Color.red)
            }
        }
        .padding(16)
    }

    private func infoText(_ item: PhotoItem) -> String {
        var parts = ["\(item.asset.pixelWidth) × \(item.asset.pixelHeight)", item.bytes.sizeText]
        if let date = item.asset.creationDate {
            parts.insert(date.formatted(date: .numeric, time: .standard), at: 0)
        }
        if item.asset.isFavorite { parts.append("Yêu thích") }
        return parts.joined(separator: "  ·  ")
    }
}
