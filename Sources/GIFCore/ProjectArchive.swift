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
            let id = decoded.frames[index].id
            if decoded.frames[index].isBlank {
                decoded.frames[index].png = Data()
                continue
            }
            guard let data = images[id.uuidString + ".png"]?.regularFileContents else { throw CodecError.invalidProject }
            _ = try ImageCodec.image(data)
            decoded.frames[index].png = data
        }
        return decoded
    }


    public static func write(_ animation: Animation) throws -> FileWrapper {
        var manifest = animation
        var images: [String: FileWrapper] = [:]
        for index in manifest.frames.indices {
            let frame = manifest.frames[index]
            if !frame.isBlank { images[frame.id.uuidString + ".png"] = FileWrapper(regularFileWithContents: frame.png) }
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
