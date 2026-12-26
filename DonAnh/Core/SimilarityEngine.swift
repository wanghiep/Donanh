import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

/// Mức độ "giống" do người dùng chọn.
enum Sensitivity: String, CaseIterable, Identifiable {
    case strict, medium, loose

    var id: String { rawValue }

    var title: String {
        switch self {
        case .strict: return "Chặt"
        case .medium: return "Vừa"
        case .loose: return "Rộng"
        }
    }

    /// Khoảng cách tối đa (0 = y hệt, khoảng 1.4 = không liên quan).
    /// Ảnh chụp sát giờ nhau được nới lỏng hơn ảnh chụp cách xa nhau.
    /// Muốn chỉnh độ nhạy của app thì sửa các con số ở đây.
    var nearInTimeLimit: Float {
        switch self {
        case .strict: return 0.35
        case .medium: return 0.50
        case .loose: return 0.65
        }
    }

    var farInTimeLimit: Float {
        switch self {
        case .strict: return 0.20
        case .medium: return 0.30
        case .loose: return 0.40
        }
    }
}

/// Đặc điểm của một ảnh, dùng để so sánh.
struct PhotoFeatures {
    var hash: UInt64
    var date: TimeInterval
    var width: Int
    var height: Int
    var isScreenshot: Bool
    /// Điểm chất lượng, cao hơn = nên giữ hơn.
    var quality: Float
}

struct ClusterMember {
    var index: Int
    /// true: gần như y hệt ảnh nên giữ. false: chỉ gần giống.
    var isIdentical: Bool
}

struct Cluster {
    /// Ảnh nên giữ (chất lượng cao nhất nhóm).
    var keeper: Int
    /// Các ảnh còn lại. Mỗi ảnh đều giống TRỰC TIẾP với `keeper`.
    var others: [ClusterMember]
}

enum SimilarityEngine {
    static let nearInTimeSeconds: TimeInterval = 10 * 60
    static let identicalDistance: Float = 0.15
    static let identicalHashBits = 4
    static let screenshotDistance: Float = 0.20
    static let screenshotHashBits = 6
    private static let blockSize = 512

    enum Relation { case none, similar, identical }

    static func relation(_ a: PhotoFeatures, _ b: PhotoFeatures,
                         distance: Float, sensitivity: Sensitivity) -> Relation {
        let hashBits = (a.hash ^ b.hash).nonzeroBitCount
        if distance <= identicalDistance, hashBits <= identicalHashBits, sameShape(a, b) {
            return .identical
        }
        // Ảnh chụp màn hình hay có bố cục giống nhau dù nội dung khác, nên xét chặt hơn.
        if a.isScreenshot || b.isScreenshot {
            return distance <= screenshotDistance && hashBits <= screenshotHashBits ? .similar : .none
        }
        let near = abs(a.date - b.date) <= nearInTimeSeconds
        let limit = near ? sensitivity.nearInTimeLimit : sensitivity.farInTimeLimit
        return distance <= limit ? .similar : .none
    }

    /// Gom nhóm. `vectors` chứa liên tiếp các vector đã chuẩn hóa (độ dài 1), mỗi vector `dimension` số.
    static func clusters(features: [PhotoFeatures], vectors: [Float], dimension: Int,
                         sensitivity: Sensitivity) -> [Cluster] {
        let count = features.count
        guard count > 1, dimension > 0, vectors.count == count * dimension else { return [] }

        var neighbors: [Int: [ClusterMember]] = [:]
        let maxDistance = max(sensitivity.nearInTimeLimit, identicalDistance, screenshotDistance)
        let minDot = 1 - maxDistance * maxDistance / 2

        forEachPair(vectors: vectors, count: count, dimension: dimension, minDot: minDot) { i, j, dot in
            let distance = max(0, 2 - 2 * dot).squareRoot()
            let relation = relation(features[i], features[j], distance: distance, sensitivity: sensitivity)
            guard relation != .none else { return }
            neighbors[i, default: []].append(ClusterMember(index: j, isIdentical: relation == .identical))
            neighbors[j, default: []].append(ClusterMember(index: i, isIdentical: relation == .identical))
        }

        // Ảnh đẹp nhất chọn trước. Nhờ vậy không có kiểu A giống B, B giống C, rồi C bị gộp nhầm với A.
        let order = neighbors.keys.sorted {
            let a = features[$0].quality, b = features[$1].quality
            return a != b ? a > b : $0 < $1
        }
        var used = Set<Int>()
        var result: [Cluster] = []
        for keeper in order where !used.contains(keeper) {
            let others = (neighbors[keeper] ?? []).filter { !used.contains($0.index) }
            guard !others.isEmpty else { continue }
            used.insert(keeper)
            others.forEach { used.insert($0.index) }
            result.append(Cluster(keeper: keeper, others: others.sorted { $0.index < $1.index }))
        }
        return result
    }

    /// Gọi `body(i, j, dot)` với mọi cặp i < j có tích vô hướng >= minDot.
    private static func forEachPair(vectors: [Float], count: Int, dimension: Int, minDot: Float,
                                    body: (Int, Int, Float) -> Void) {
        var transposed = [Float](repeating: 0, count: blockSize * dimension)
        var dots = [Float](repeating: 0, count: blockSize * blockSize)

        for colStart in stride(from: 0, to: count, by: blockSize) {
            let cols = min(blockSize, count - colStart)
            transpose(vectors, from: colStart * dimension, rows: cols, columns: dimension, into: &transposed)

            for rowStart in stride(from: 0, through: colStart, by: blockSize) {
                let rows = min(blockSize, count - rowStart)
                multiply(vectors, from: rowStart * dimension, transposed, rows: rows, cols: cols,
                         dimension: dimension, into: &dots)
                dots.withUnsafeBufferPointer { buffer in
                    for r in 0..<rows {
                        let i = rowStart + r
                        let firstCol = rowStart == colStart ? r + 1 : 0
                        var c = firstCol
                        while c < cols {
                            let dot = buffer[r * cols + c]
                            if dot >= minDot { body(i, colStart + c, dot) }
                            c += 1
                        }
                    }
                }
            }
        }
    }

    private static func transpose(_ source: [Float], from offset: Int, rows: Int, columns: Int,
                                  into output: inout [Float]) {
        source.withUnsafeBufferPointer { src in
            output.withUnsafeMutableBufferPointer { dst in
                #if canImport(Accelerate)
                vDSP_mtrans(src.baseAddress! + offset, 1, dst.baseAddress!, 1,
                            vDSP_Length(columns), vDSP_Length(rows))
                #else
                for r in 0..<rows {
                    for c in 0..<columns { dst[c * rows + r] = src[offset + r * columns + c] }
                }
                #endif
            }
        }
    }

    private static func multiply(_ a: [Float], from offset: Int, _ b: [Float], rows: Int, cols: Int,
                                 dimension: Int, into output: inout [Float]) {
        a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                output.withUnsafeMutableBufferPointer { out in
                    #if canImport(Accelerate)
                    vDSP_mmul(pa.baseAddress! + offset, 1, pb.baseAddress!, 1, out.baseAddress!, 1,
                              vDSP_Length(rows), vDSP_Length(cols), vDSP_Length(dimension))
                    #else
                    for r in 0..<rows {
                        for c in 0..<cols { out[r * cols + c] = 0 }
                        for k in 0..<dimension {
                            let v = pa[offset + r * dimension + k]
                            for c in 0..<cols { out[r * cols + c] += v * pb[k * cols + c] }
                        }
                    }
                    #endif
                }
            }
        }
    }

    private static func sameShape(_ a: PhotoFeatures, _ b: PhotoFeatures) -> Bool {
        guard a.height > 0, b.height > 0 else { return false }
        let ra = Double(a.width) / Double(a.height), rb = Double(b.width) / Double(b.height)
        return abs(ra - rb) / max(ra, rb) < 0.02
    }
}
