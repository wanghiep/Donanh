import SwiftUI

struct ViewerTarget: Identifiable {
    let groupID: String
    let itemID: String
    var id: String { itemID }
}

struct ResultsView: View {
    @EnvironmentObject private var store: PhotoStore
    @State private var viewer: ViewerTarget?
    @State private var showsReview = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    header
                    ForEach(store.visibleGroups) { group in
                        GroupCard(group: group) { item in
                            viewer = ViewerTarget(groupID: group.id, itemID: item.id)
                        }
                    }
                    if store.visibleGroups.isEmpty { emptyState }
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Dọn Ảnh")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { menu }
            }
            .safeAreaInset(edge: .bottom) {
                if !store.selected.isEmpty { deleteBar }
            }
        }
        .fullScreenCover(item: $viewer) { target in
            ViewerView(target: target)
        }
        .sheet(isPresented: $showsReview) {
            ReviewView()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let message = store.message {
                notice(message, icon: "info.circle.fill")
            }
            if store.isLimitedAccess {
                notice("App chỉ được xem một phần ảnh nên có thể sót.", icon: "exclamationmark.triangle.fill")
                Button("Cho phép truy cập đầy đủ") { openSettings() }
                    .font(.subheadline)
            }
            if store.unreadableCount > 0 {
                notice("\(store.unreadableCount) ảnh không đọc được nên chưa được so sánh.",
                       icon: "exclamationmark.triangle.fill")
            }
            Text("\(store.groups.count) nhóm ảnh, có thể giảm khoảng \(store.suggestedBytes.sizeText)")
                .font(.headline)
            Picker("Loại", selection: $store.filter) {
                ForEach(GroupFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private func notice(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 44))
                .foregroundStyle(.green)
            Text("Không còn nhóm nào ở mục này")
                .font(.headline)
            Text("Thử đổi độ nhạy sang Rộng trong menu để tìm thêm.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private var menu: some View {
        Menu {
            Button("Chọn mọi ảnh được đề xuất") { store.applyAllVisibleSuggestions() }
            Button("Bỏ chọn tất cả") { store.clearAll() }
            Picker("Độ nhạy", selection: sensitivityBinding) {
                ForEach(Sensitivity.allCases) { level in
                    Text("Độ nhạy: \(level.title)").tag(level)
                }
            }
            Button("Quét lại từ đầu") { store.startScan() }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Tùy chọn")
    }

    private var sensitivityBinding: Binding<Sensitivity> {
        Binding(
            get: { store.sensitivity },
            set: { level in
                store.sensitivity = level
                Task { await store.regroup() }
            }
        )
    }

    private var deleteBar: some View {
        Button {
            showsReview = true
        } label: {
            Text("Xem lại \(store.selected.count) ảnh đã chọn (\(store.selectedBytes.sizeText))")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .padding(16)
        .background(.bar)
    }
}

private struct GroupCard: View {
    @EnvironmentObject private var store: PhotoStore
    let group: PhotoGroup
    let open: (PhotoItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(group.isIdentical ? "Giống nhau" : "Gần giống")
                    .font(.headline)
                Text("\(group.items.count) ảnh")
                    .foregroundStyle(.secondary)
                Spacer()
                if let date = group.items.first?.asset.creationDate {
                    Text(date.formatted(date: .numeric, time: .omitted))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(group.items) { item in
                        PhotoTile(item: item, open: { open(item) })
                    }
                }
            }
            .frame(height: 166)
            HStack {
                if store.hasAppliedSuggestion(group) {
                    Button("Bỏ chọn") { store.clearSelection(group) }
                } else {
                    Button("Chọn theo đề xuất") { store.applySuggestion(group) }
                }
                Spacer()
                Button("Giữ tất cả") { store.ignore(group) }
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline.weight(.medium))
            .buttonStyle(.borderless)
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

private struct PhotoTile: View {
    @EnvironmentObject private var store: PhotoStore
    let item: PhotoItem
    let open: () -> Void

    var body: some View {
        let isSelected = store.selected.contains(item.id)
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                Button(action: open) {
                    AssetImage(asset: item.asset, pixelSize: 360)
                        .frame(width: 120, height: 120)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(isSelected ? Color.red : Color.clear, lineWidth: 3)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Xem ảnh lớn")
                if item.canDelete { SelectButton(item: item) }
            }
            Text(caption(isSelected: isSelected))
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? Color.red : (item.isKeeper ? Color.green : Color.secondary))
            Text(item.bytes.sizeText)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func caption(isSelected: Bool) -> String {
        if isSelected { return "Sẽ xóa" }
        if item.isKeeper { return "Nên giữ" }
        if !item.canDelete { return "Không xóa được" }
        if item.asset.isFavorite { return "Yêu thích" }
        return "Đề xuất xóa"
    }
}

/// Nút tròn để chọn hoặc bỏ chọn xóa một ảnh.
struct SelectButton: View {
    @EnvironmentObject private var store: PhotoStore
    let item: PhotoItem

    var body: some View {
        let isSelected = store.selected.contains(item.id)
        Button {
            store.toggle(item)
        } label: {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 24))
                .foregroundStyle(.white)
                .background(Circle().fill(isSelected ? Color.red : Color.black.opacity(0.35)))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelected ? "Bỏ chọn xóa" : "Chọn để xóa")
    }
}
