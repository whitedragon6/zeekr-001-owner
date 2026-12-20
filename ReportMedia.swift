import AVFoundation
import CoreTransferable
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import Vision

enum ReportMedia {
    enum Failure: LocalizedError {
        case count, tooLarge, tooLong, unreadable, unavailable
        var errorDescription: String? {
            switch self {
            case .count: return "请一次选择 1 至 30 项截图或录屏。"
            case .tooLarge: return "单张图片请控制在 32 MB 内，单段录屏请控制在 512 MB 内。"
            case .tooLong: return "这批媒体超过 360 帧，请分批导入或剪短录屏。"
            case .unreadable: return "无法识别所选图片或录屏，请检查文件是否完整。"
            case .unavailable: return "无法从照片读取所选媒体，请确认原件已在本机可用。"
            }
        }
    }

    static func scan(_ items: [PhotosPickerItem],
                     consume: @escaping @MainActor ([String]) -> Void,
                     progress: @escaping @MainActor (Double) -> Void) async throws {
        try await process(count: items.count, load: { i in
            guard let media = try await items[i].loadTransferable(type: Selection.self) else {
                throw Failure.unavailable
            }
            return media
        }, consume: consume, progress: progress)
    }

    private enum Selection: Transferable {
        case image(CGImage)
        case movie(TemporaryMovie)

        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .movie) { file in
                Selection.movie(try TemporaryMovie(file.file))
            }
            FileRepresentation(importedContentType: .image) { file in
                try Selection.photo(file.file)
            }
        }

        static func photo(_ url: URL) throws -> Selection {
            try checkSize(url, megabytes: 32)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3200
            ]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { throw Failure.unreadable }
            return .image(image)
        }
    }

    private static func checkSize(_ url: URL, megabytes: Int) throws {
        try Task.checkCancellation()
        guard url.isFileURL, let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0 else { throw Failure.unreadable }
        guard size <= megabytes * 1024 * 1024 else { throw Failure.tooLarge }
    }

    // A picker file URL is only valid inside its transfer callback. Keep one scoped copy.
    private final class TemporaryMovie: Sendable {
        let url: URL
        init(_ source: URL) throws {
            try checkSize(source, megabytes: 512)
            let fm = FileManager.default
            url = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(source.pathExtension.isEmpty ? "mov" : source.pathExtension)
            do { try fm.copyItem(at: source, to: url) }
            catch { try? fm.removeItem(at: url); throw Failure.unavailable }
        }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    private static func process(count: Int, load: @escaping @Sendable (Int) async throws -> Selection,
                                consume: @escaping @MainActor ([String]) -> Void,
                                progress: @escaping @MainActor (Double) -> Void) async throws {
        guard (1...30).contains(count) else { throw Failure.count }
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) {
            await progress(0)
            var budget = 360
            for i in 0..<count {
                try Task.checkCancellation()
                guard budget > 0 else { throw Failure.tooLong }
                let media: Selection
                do { media = try await load(i) }
                catch let failure as Failure { throw failure }
                catch { throw Failure.unavailable }
                try Task.checkCancellation()

                func deliver(_ image: CGImage, _ fraction: Double) async throws {
                    try Task.checkCancellation()
                    let fields = try autoreleasepool { try recognize(image) }
                    try Task.checkCancellation()
                    await consume(fields)
                    try Task.checkCancellation()
                    await progress((Double(i) + fraction) / Double(count))
                }

                switch media {
                case .image(let image):
                    budget -= 1
                    try await deliver(image, 1)
                case .movie(let file):
                    defer { try? FileManager.default.removeItem(at: file.url) }
                    let asset = AVURLAsset(url: file.url, options: [
                        AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
                    ])
                    let duration = try await asset.load(.duration).seconds
                    guard duration.isFinite, duration > 0 else { throw Failure.unreadable }
                    let step = 0.9
                    guard duration <= Double(budget) * step else { throw Failure.tooLong }
                    let frames = Int(ceil(duration / step))
                    budget -= frames
                    let generator = AVAssetImageGenerator(asset: asset)
                    generator.appliesPreferredTrackTransform = true
                    generator.maximumSize = CGSize(width: 3200, height: 3200)
                    generator.requestedTimeToleranceBefore = CMTime(seconds: 0.12, preferredTimescale: 600)
                    generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
                    for j in 0..<frames {
                        try Task.checkCancellation()
                        let t = CMTime(seconds: Double(j) * step, preferredTimescale: 600)
                        let frame = try await generator.image(at: t)
                        try await deliver(frame.image, Double(j + 1) / Double(frames))
                    }
                }
            }
        }
        try await withTaskCancellationHandler {
            do {
                try await worker.value
                try Task.checkCancellation()
            } catch {
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                throw (error as? Failure) ?? .unreadable
            }
        } onCancel: { worker.cancel() }
    }

    private static func recognize(_ image: CGImage) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        let observations = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var rows = [[VNRecognizedTextObservation]]()
        for item in observations {
            let box = item.boundingBox
            if let anchor = rows.last?.first?.boundingBox,
               abs(anchor.midY - box.midY) <= max(anchor.height, box.height) * 0.45 {
                rows[rows.count - 1].append(item)
            } else { rows.append([item]) }
        }
        return rows.flatMap { row in
            row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                .compactMap { $0.topCandidates(1).first?.string }
        }
    }
}
