import Foundation

public enum ProjectArchive {
    public static func read(_ file: FileWrapper) throws -> Animation {
        guard let children = file.fileWrappers,
              let manifest = children["project.json"]?.regularFileContents,
              let images = children["Frames"]?.fileWrappers else { throw CodecError.invalidProject }
        var decoded = try JSONDecoder().decode(Animation.self, from: manifest)
        guard (1...Animation.maximumDimension).contains(decoded.width),
              (1...Animation.maximumDimension).contains(decoded.height),
              (1...Animation.maximumDimension).contains(decoded.originalWidth),
              (1...Animation.maximumDimension).contains(decoded.originalHeight),
              decoded.fps.isFinite, (0.002...100).contains(decoded.fps),
              (0...65536).contains(decoded.plays),
              Set(decoded.frames.map(\.id)).count == decoded.frames.count else { throw CodecError.invalidProject }
        for index in decoded.frames.indices {
            let frame = decoded.frames[index]
            guard frame.objects.allSatisfy(\.isValid), Set(frame.objects.map(\.id)).count == frame.objects.count,
                  !frame.isBlank || (!frame.isDrawingCanvas && frame.objects.isEmpty) else { throw CodecError.invalidProject }
            if frame.isBlank || frame.isDrawingCanvas {
                decoded.frames[index].png = Data()
                continue
            }
            guard let data = images[sourceName(frame)]?.regularFileContents else { throw CodecError.invalidProject }
            _ = try ImageCodec.image(data)
            decoded.frames[index].png = data
        }
        return decoded
    }


    private static func sourceName(_ frame: Frame) -> String {
        frame.id.uuidString + (frame.objects.isEmpty ? ".png" : "-source.png")
    }

    public static func write(_ animation: Animation) throws -> FileWrapper {
        var manifest = animation
        var images: [String: FileWrapper] = [:]
        for index in manifest.frames.indices {
            let frame = manifest.frames[index]
            if !frame.isBlank && !frame.isDrawingCanvas { images[sourceName(frame)] = FileWrapper(regularFileWithContents: frame.png) }
            manifest.frames[index].png = Data()
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return FileWrapper(directoryWithFileWrappers: [
            "project.json": FileWrapper(regularFileWithContents: try encoder.encode(manifest)),
            "Frames": FileWrapper(directoryWithFileWrappers: images)
        ])
    }
}
