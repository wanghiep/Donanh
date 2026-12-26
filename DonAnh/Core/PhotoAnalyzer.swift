import Photos
import UIKit
import Vision

struct PhotoAnalysis {
    var features: PhotoFeatures
    /// Vector đặc trưng do Vision của Apple tính, đã chuẩn hóa về độ dài 1.
    var vector: [Float]
}

/// Đọc ảnh thu nhỏ và rút đặc điểm. Tất cả chạy trên máy, không gửi ảnh đi đâu.
enum PhotoAnalyzer {
    private static let queue = DispatchQueue(label: "donanh.analyze", qos: .userInitiated, attributes: .concurrent)

    static func analyze(_ asset: PHAsset) async -> PhotoAnalysis? {
        await withCheckedContinuation { continuation in
            queue.async {
                let result = autoreleasepool { analyzeNow(asset) }
                continuation.resume(returning: result)
            }
        }
    }

    private static func analyzeNow(_ asset: PHAsset) -> PhotoAnalysis? {
        // Thử bản có sẵn trên máy trước, không có mới tải bản nhỏ từ iCloud.
        guard let image = thumbnail(asset, network: false) ?? thumbnail(asset, network: true),
              let cgImage = uprightCGImage(image),
              let hash = differenceHash(cgImage) else { return nil }

        let printRequest = VNGenerateImageFeaturePrintRequest()
        printRequest.revision = VNGenerateImageFeaturePrintRequestRevision2
        printRequest.imageCropAndScaleOption = .scaleFill
        let faceRequest = VNDetectFaceCaptureQualityRequest()

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([printRequest])
        } catch {
            return nil
        }
        // Không chấm được khuôn mặt cũng không sao.
        try? handler.perform([faceRequest])

        guard let observation = printRequest.results?.first,
              let vector = normalizedVector(observation) else { return nil }

        let faceScores = (faceRequest.results ?? []).compactMap { $0.faceCaptureQuality }
        let faceQuality = faceScores.isEmpty ? 0 : faceScores.reduce(0, +) / Float(faceScores.count)

        let features = PhotoFeatures(
            hash: hash,
            date: asset.creationDate?.timeIntervalSince1970 ?? 0,
            width: asset.pixelWidth,
            height: asset.pixelHeight,
            isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot),
            quality: qualityScore(asset, sharpness: sharpness(cgImage), faceQuality: faceQuality)
        )
        return PhotoAnalysis(features: features, vector: vector)
    }

    /// Ưu tiên: Yêu thích > đã chỉnh sửa > độ phân giải, độ nét, khuôn mặt đẹp.
    private static func qualityScore(_ asset: PHAsset, sharpness: Float, faceQuality: Float) -> Float {
        let megapixels = Float(asset.pixelWidth) * Float(asset.pixelHeight) / 1_000_000
        var score = 2 * log2(max(megapixels, 0.01)) + 0.5 * log2(sharpness + 1) + 6 * faceQuality
        if asset.isFavorite { score += 100 }
        if asset.hasAdjustments { score += 10 }
        return score
    }

    private static func thumbnail(_ asset: PHAsset, network: Bool) -> UIImage? {
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = network
        var result: UIImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 360, height: 360),
                                              contentMode: .aspectFit, options: options) { image, _ in
            result = image
        }
        return result
    }

    private static func uprightCGImage(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cgImage = image.cgImage { return cgImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: image.size)) }.cgImage
    }

    private static func normalizedVector(_ observation: VNFeaturePrintObservation) -> [Float]? {
        guard observation.elementType == .float else { return nil }
        var values = [Float](repeating: 0, count: observation.elementCount)
        let copied = values.withUnsafeMutableBytes { observation.data.copyBytes(to: $0) }
        guard copied == values.count * MemoryLayout<Float>.size else { return nil }
        let length = values.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard length > 0, length.isFinite else { return nil }
        for i in values.indices { values[i] /= length }
        return values
    }

    private static func grayPixels(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    /// "Vân tay" 64 bit theo sáng tối: hai bản sao của cùng một ảnh có vân tay gần như trùng nhau.
    private static func differenceHash(_ image: CGImage) -> UInt64? {
        guard let pixels = grayPixels(image, width: 9, height: 8) else { return nil }
        var hash: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                hash <<= 1
                if pixels[y * 9 + x] > pixels[y * 9 + x + 1] { hash |= 1 }
            }
        }
        return hash
    }

    /// Phương sai Laplacian: ảnh càng nét thì số càng lớn.
    private static func sharpness(_ image: CGImage) -> Float {
        let width = 256
        let height = max(3, min(512, width * image.height / max(image.width, 1)))
        guard let p = grayPixels(image, width: width, height: height) else { return 0 }
        var sum: Float = 0, sumOfSquares: Float = 0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width + x
                let neighbors = Int(p[i - 1]) + Int(p[i + 1]) + Int(p[i - width]) + Int(p[i + width])
                let value = Float(4 * Int(p[i]) - neighbors)
                sum += value
                sumOfSquares += value * value
            }
        }
        let n = Float((height - 2) * (width - 2))
        let mean = sum / n
        return max(0, sumOfSquares / n - mean * mean)
    }
}
