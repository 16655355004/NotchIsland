import AppKit
import Foundation
import Vision

/// Fully offline, zero-permission native OCR service powered by Apple's `Vision` framework.
/// Always executes off the main thread so the Dynamic Island stays locked at full refresh rate.
enum ImageOCRService {
    static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "tif", "bmp", "gif"
    ]

    static func isSupportedImageURL(_ url: URL) -> Bool {
        supportedImageExtensions.contains(url.pathExtension.lowercased())
    }

    static func recognizeText(fromFileURL url: URL) async -> Result<String, Error> {
        await Task.detached(priority: .userInitiated) {
            guard let nsImage = NSImage(contentsOf: url) else {
                return .failure(OCRError.unreadableImage)
            }
            return performVisionOCR(on: nsImage)
        }.value
    }

    static func recognizeText(fromImage image: NSImage) async -> Result<String, Error> {
        // Extract CGImage safely before hopping off-main if needed
        let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        return await Task.detached(priority: .userInitiated) {
            if let cgImage {
                return performVisionOCR(on: cgImage)
            }
            return performVisionOCR(on: image)
        }.value
    }

    private static func performVisionOCR(on image: NSImage) -> Result<String, Error> {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return .failure(OCRError.unreadableImage)
        }
        return performVisionOCR(on: cgImage)
    }

    private static func performVisionOCR(on cgImage: CGImage) -> Result<String, Error> {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            let observations = request.results ?? []
            let lines = observations.compactMap { $0.topCandidates(1).first?.string }
            let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if joined.isEmpty {
                return .failure(OCRError.noTextDetected)
            }
            return .success(joined)
        } catch {
            return .failure(error)
        }
    }

    enum OCRError: LocalizedError {
        case unreadableImage
        case noTextDetected

        var errorDescription: String? {
            switch self {
            case .unreadableImage: return "无法读取该图片内容"
            case .noTextDetected: return "图片中未识别到有效文字"
            }
        }
    }
}
