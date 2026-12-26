import Photos
import SwiftUI
import UIKit

/// Hiện một ảnh từ thư viện, tự tải bản đúng kích thước.
struct AssetImage: View {
    let asset: PHAsset
    let pixelSize: CGFloat
    var fills = true

    @State private var image: UIImage?
    @State private var requestID: PHImageRequestID?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: fills ? .fill : .fit)
            } else {
                Color.gray.opacity(0.2)
                ProgressView()
            }
        }
        .onAppear { load() }
        .onDisappear { cancel() }
    }

    private func load() {
        guard image == nil, requestID == nil else { return }
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        requestID = PHImageManager.default().requestImage(
            for: asset, targetSize: CGSize(width: pixelSize, height: pixelSize),
            contentMode: fills ? .aspectFill : .aspectFit, options: options
        ) { result, _ in
            if let result { image = result }
        }
    }

    private func cancel() {
        if let requestID { PHImageManager.default().cancelImageRequest(requestID) }
        requestID = nil
        image = nil
    }
}
