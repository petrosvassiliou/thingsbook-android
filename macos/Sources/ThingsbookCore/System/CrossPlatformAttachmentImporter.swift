import Foundation
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

public enum AttachmentImportPreparationError: LocalizedError {
    case tooLarge
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .tooLarge: return "attachment_too_large"
        case .unreadable: return "Unable to read selected file."
        }
    }
}

public enum CrossPlatformAttachmentImporter {
    public static let maxAttachmentBytes = 5 * 1024 * 1024
    private static let maxRawImageCandidateBytes = 25 * 1024 * 1024
    private static let imageCompressThresholdBytes = 450 * 1024
    private static let maxImageEdgePixels: CGFloat = 1440

    public static func prepareFileForImport(url: URL) throws -> (fileName: String, mimeType: String, data: Data) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        guard let rawData = try? Data(contentsOf: url), !rawData.isEmpty else {
            throw AttachmentImportPreparationError.unreadable
        }
        let originalName = url.lastPathComponent.isEmpty ? "attachment" : url.lastPathComponent
        return try prepareRawDataForImport(rawData: rawData, originalName: originalName)
    }

    public static func prepareRawDataForImport(
        rawData: Data,
        originalName: String,
        mimeTypeHint: String? = nil
    ) throws -> (fileName: String, mimeType: String, data: Data) {
        guard !rawData.isEmpty else {
            throw AttachmentImportPreparationError.unreadable
        }
        let ext = (originalName as NSString).pathExtension.lowercased()
        let utType = UTType(filenameExtension: ext)
        var detectedMime = mimeTypeHint ?? utType?.preferredMIMEType ?? fallbackMimeType(forExtension: ext)

        let isRasterImage = detectedMime.hasPrefix("image/")
            && detectedMime != "image/svg+xml"
            && detectedMime != "image/gif"

        if !isRasterImage && rawData.count > maxAttachmentBytes {
            throw AttachmentImportPreparationError.tooLarge
        }
        if isRasterImage && rawData.count > maxRawImageCandidateBytes {
            throw AttachmentImportPreparationError.tooLarge
        }

        var finalData = rawData
        var finalName = originalName.isEmpty ? "attachment" : originalName

        let needsImageTranscode = isRasterImage && (
            rawData.count > imageCompressThresholdBytes ||
            detectedMime == "image/heic" ||
            detectedMime == "image/heif" ||
            detectedMime == "image/tiff"
        )

        if needsImageTranscode, let compressed = downscaleAndCompressJPEG(rawData: rawData) {
            finalData = compressed
            detectedMime = "image/jpeg"
            let baseName = (finalName as NSString).deletingPathExtension
            let cleanBase = baseName.isEmpty ? "photo" : baseName
            finalName = "\(cleanBase).jpg"
        }

        guard finalData.count <= maxAttachmentBytes else {
            throw AttachmentImportPreparationError.tooLarge
        }

        return (finalName, detectedMime, finalData)
    }

    private static func downscaleAndCompressJPEG(rawData: Data) -> Data? {
        #if canImport(UIKit)
        guard let image = UIImage(data: rawData) else { return nil }
        let pixelW = image.size.width * image.scale
        let pixelH = image.size.height * image.scale
        guard pixelW > 0, pixelH > 0 else { return nil }
        let longest = max(pixelW, pixelH)
        let ratio = longest > maxImageEdgePixels ? (maxImageEdgePixels / longest) : 1.0
        let targetSize = CGSize(width: max(1, round(pixelW * ratio)), height: max(1, round(pixelH * ratio)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        for quality in [0.82, 0.72, 0.60, 0.48] {
            if let jpeg = resized.jpegData(compressionQuality: quality),
               jpeg.count <= maxAttachmentBytes {
                return jpeg
            }
        }
        return resized.jpegData(compressionQuality: 0.4)
        #elseif canImport(AppKit)
        guard let image = NSImage(data: rawData) else { return nil }
        var pixelWidth: CGFloat = image.size.width
        var pixelHeight: CGFloat = image.size.height
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            pixelWidth = CGFloat(rep.pixelsWide)
            pixelHeight = CGFloat(rep.pixelsHigh)
        }
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        let longestEdge = max(pixelWidth, pixelHeight)
        let scale = longestEdge > maxImageEdgePixels ? (maxImageEdgePixels / longestEdge) : 1.0
        let targetW = max(1, Int((pixelWidth * scale).rounded()))
        let targetH = max(1, Int((pixelHeight * scale).rounded()))
        guard let bitmapRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetW,
            pixelsHigh: targetH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        bitmapRep.size = NSSize(width: targetW, height: targetH)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmapRep)
        NSColor.white.setFill()
        NSBezierPath.fill(NSRect(x: 0, y: 0, width: targetW, height: targetH))
        image.draw(
            in: NSRect(x: 0, y: 0, width: targetW, height: targetH),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()
        for quality in [0.82, 0.72, 0.60, 0.48] {
            if let jpeg = bitmapRep.representation(using: .jpeg, properties: [.compressionFactor: quality]),
               jpeg.count <= maxAttachmentBytes {
                return jpeg
            }
        }
        return bitmapRep.representation(using: .jpeg, properties: [.compressionFactor: 0.4])
        #else
        return nil
        #endif
    }

    private static func fallbackMimeType(forExtension ext: String) -> String {
        switch ext {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "heic": return "image/heic"
        case "pdf": return "application/pdf"
        case "txt", "md": return "text/plain"
        case "csv": return "text/csv"
        case "json": return "application/json"
        default: return "application/octet-stream"
        }
    }
}
