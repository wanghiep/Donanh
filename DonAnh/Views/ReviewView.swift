import SwiftUI

/// Bước hỏi lại trước khi xóa: hiện đủ các ảnh sắp xóa.
struct ReviewView: View {
    @EnvironmentObject private var store: PhotoStore
    @Environment(\.dismiss) private var dismiss
    /// Giữ nguyên danh sách lúc mở, để bỏ chọn nhầm vẫn chọn lại được.
    @State private var items: [PhotoItem] = []

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 6)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Bỏ dấu ở ảnh nào bạn muốn giữ lại.")
                        .foregroundStyle(.secondary)
                    if store.fullySelectedGroupCount > 0 {
                        Label("Có \(store.fullySelectedGroupCount) nhóm sẽ bị xóa hết, không giữ lại ảnh nào.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                    }
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(items) { item in tile(item) }
                    }
                    Text("Nếu bạn bật Ảnh iCloud, ảnh cũng bị xóa trên các thiết bị khác. Ảnh nằm trong \"Đã xóa gần đây\" khoảng 30 ngày, lấy lại được trong thời gian đó.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .navigationTitle("Xóa những ảnh này?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Quay lại") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { deleteButton }
        }
        .onAppear {
            if items.isEmpty { items = store.selectedItems }
        }
        .interactiveDismissDisabled(store.isDeleting)
    }

    private func tile(_ item: PhotoItem) -> some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { AssetImage(asset: item.asset, pixelSize: 360) }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .opacity(store.selected.contains(item.id) ? 1 : 0.4)
            .overlay(alignment: .topTrailing) { SelectButton(item: item) }
    }

    private var deleteButton: some View {
        Button {
            Task {
                if await store.deleteSelected() { dismiss() }
            }
        } label: {
            Text("Xóa \(store.selected.count) ảnh (\(store.selectedBytes.sizeText))")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .disabled(store.selected.isEmpty || store.isDeleting)
        .padding(16)
        .background(.bar)
    }
}
