import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var store: PhotoStore

    var body: some View {
        switch store.phase {
        case .start:
            StartView()
        case .denied:
            DeniedView()
        case .scanning(let done, let total):
            ScanningView(done: done, total: total)
        case .grouping:
            ProgressView("Đang gom nhóm ảnh…")
        case .results:
            ResultsView()
        }
    }
}

private struct StartView: View {
    @EnvironmentObject private var store: PhotoStore

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "photo.stack")
                .font(.system(size: 72))
                .foregroundStyle(Color.accentColor)
            Text("Dọn Ảnh")
                .font(.largeTitle.bold())
            Text("Tìm ảnh giống và gần giống nhau, đề xuất ảnh nên xóa. Bạn duyệt rồi mới xóa.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Spacer()
            Label("Ảnh được xử lý ngay trên iPhone, không gửi đi đâu", systemImage: "lock.shield")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button {
                store.startScan()
            } label: {
                Text("Quét thư viện ảnh")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
    }
}

private struct DeniedView: View {
    @EnvironmentObject private var store: PhotoStore

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("App chưa được phép xem ảnh")
                .font(.title3.bold())
            Text("Mở Cài đặt, chọn Ảnh rồi chọn Truy cập đầy đủ.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Mở Cài đặt") { openSettings() }
                .buttonStyle(.borderedProminent)
            Button("Thử lại") { store.startScan() }
        }
        .padding(24)
    }
}

private struct ScanningView: View {
    @EnvironmentObject private var store: PhotoStore
    let done: Int
    let total: Int

    var body: some View {
        VStack(spacing: 16) {
            ProgressView(value: Double(done), total: Double(max(total, 1)))
            Text("Đang xem \(done) / \(total) ảnh")
                .font(.headline)
                .monospacedDigit()
            Text("Hãy để app mở cho đến khi quét xong.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("Dừng") { store.cancelScan() }
        }
        .padding(32)
    }
}

@MainActor
func openSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url)
    }
}
