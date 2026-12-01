import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum CodecError: LocalizedError, Sendable {
    case unreadable(String), invalidCanvas, encoding, empty, invalidProject, blankFrames

    public var errorDescription: String? {
        switch self {
        case .unreadable(let name): L10n.text("無法讀取「%@」。請確認檔案格式及內容是否正常。", String(describing: name))
        case .invalidCanvas: L10n.text("圖片尺寸超出支援範圍（1–8192 px）。")
        case .encoding: L10n.text("無法產生圖片檔案。")
        case .empty: L10n.text("請先加入至少一張畫面。")
        case .blankFrames: L10n.text("請先填入或刪除空白幀。")
        case .invalidProject: L10n.text("專案內容不完整或格式不受支援。")
        }
    }
}

public enum ImageCodec {
    public static func image(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw CodecError.unreadable(L10n.text("圖片"))
        }
        return image
    }

    public static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw CodecError.encoding
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CodecError.encoding }
        return data as Data
    }

    public static func read(_ urls: [URL]) throws -> Animation {
        var result = Animation()
        let sorted = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for url in sorted {
            try Task.checkCancellation()
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                throw CodecError.unreadable(url.lastPathComponent)
            }
            let isGIF = CGImageSourceGetType(source) as String? == UTType.gif.identifier
            let count = isGIF ? CGImageSourceGetCount(source) : 1
            guard count > 0 else { throw CodecError.unreadable(url.lastPathComponent) }
            let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
            if result.frames.isEmpty, isGIF {
                let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                if let repeats = (gif?[kCGImagePropertyGIFLoopCount] as? NSNumber)?.intValue {
                    result.plays = min(65536, max(0, repeats))
                } else { result.plays = 1 }
            }
            for index in 0..<count {
                try Task.checkCancellation()
                let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
                let width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
                let height = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
                guard (1...Animation.maximumDimension).contains(width), (1...Animation.maximumDimension).contains(height) else { throw CodecError.invalidCanvas }
                let decoded: CGImage?
                if isGIF {
                    decoded = CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
                } else {
                    decoded = CGImageSourceCreateThumbnailAtIndex(source, index, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: max(width, height)
                    ] as CFDictionary)
                }
                guard let image = decoded else { throw CodecError.unreadable(url.lastPathComponent) }
                if result.frames.isEmpty {
                    result.originalWidth = image.width
                    result.originalHeight = image.height
                    result.resize(width: image.width, height: image.height)
                }
                let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
                    ?? (gif?[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue ?? 0.1
                let ms = delay.isFinite ? Int(min(655.35, max(0.01, delay)) * 1000 + 0.5) : 100
                result.frames.append(Frame(png: try png(image), name: url.deletingPathExtension().lastPathComponent + (count > 1 ? "-\(index + 1)" : ""), milliseconds: ms))
            }
        }
        guard !result.frames.isEmpty else { throw CodecError.empty }
        return result
    }

    public static func render(_ frame: Frame, using animation: Animation) throws -> CGImage {
        guard !frame.isBlank else { throw CodecError.blankFrames }
        let image = frame.isDrawingCanvas ? nil : try image(frame.png)
        let width = animation.width
        let height = animation.height
        guard (1...Animation.maximumDimension).contains(width), (1...Animation.maximumDimension).contains(height),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CodecError.invalidCanvas
        }
        let size = CGSize(width: width, height: height)
        context.clear(CGRect(origin: .zero, size: size))
        drawBase(image, in: context, size: size, animation: animation)
        DrawingRenderer.draw(frame.objects, in: context, size: size, animation: animation)
        guard let rendered = context.makeImage() else { throw CodecError.encoding }
        return rendered
    }

    public static func drawBase(_ image: CGImage?, in context: CGContext, size: CGSize, animation: Animation) {
        let bounds = CGRect(origin: .zero, size: size)
        if let background = animation.background {
            context.setFillColor(background.color)
            context.fill(bounds)
        }
        guard let image else { return }
        let sx = size.width / CGFloat(image.width)
        let sy = size.height / CGFloat(image.height)
        let factor = animation.fit == .cover ? max(sx, sy) : min(sx, sy)
        let imageSize = animation.fit == .stretch ? size : CGSize(width: CGFloat(image.width) * factor, height: CGFloat(image.height) * factor)
        let rect = CGRect(x: (size.width - imageSize.width) / 2, y: (size.height - imageSize.height) / 2, width: imageSize.width, height: imageSize.height)
        context.interpolationQuality = animation.resampling == .pixel ? .none : .high
        context.draw(image, in: rect)
    }

    public static func pngData(_ frame: Frame, using animation: Animation, original: Bool) throws -> Data {
        guard !frame.isBlank else { throw CodecError.blankFrames }
        if original && !frame.hasDrawingContent { return frame.png }
        var canvas = animation
        if original { canvas.resize(width: canvas.originalWidth, height: canvas.originalHeight) }
        return try png(render(frame, using: canvas))
    }

    public static func thumbnail(_ frame: Frame, using animation: Animation, maximum: Int = 256) throws -> CGImage {
        var canvas = animation
        let factor = min(1.0, Double(maximum) / Double(max(canvas.width, canvas.height)))
        canvas.resize(width: max(1, Int(Double(canvas.width) * factor)), height: max(1, Int(Double(canvas.height) * factor)))
        return try render(frame, using: canvas)
    }

    public static func gif(_ animation: Animation, progress: @Sendable (Double) -> Void = { _ in }) throws -> Data {
        guard !animation.frames.isEmpty else { throw CodecError.empty }
        guard animation.blankCount == 0 else { throw CodecError.blankFrames }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, animation.frames.count, nil) else { throw CodecError.encoding }
        if animation.plays != 1 {
            CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: min(65536, max(0, animation.plays))]] as CFDictionary)
        }
        for (index, frame) in animation.frames.enumerated() {
            try Task.checkCancellation()
            let delay = Double(animation.delay(for: frame)) / 1000
            let options = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary
            CGImageDestinationAddImage(destination, try render(frame, using: animation), options)
            progress(Double(index + 1) / Double(animation.frames.count + 1))
        }
        guard CGImageDestinationFinalize(destination) else { throw CodecError.encoding }
        try Task.checkCancellation()
        progress(1)
        return data as Data
    }
}
