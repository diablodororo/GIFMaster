import SwiftUI
import UniformTypeIdentifiers
import GIFCore

extension UTType {
    static let gifMaster = UTType(exportedAs: "com.gifmaster.project", conformingTo: .package)
}

struct ProjectDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.gifMaster] }
    static var writableContentTypes: [UTType] { [.gifMaster] }

    var animation = GIFCore.Animation()

    init() {}

    init(configuration: ReadConfiguration) throws {
        guard let children = configuration.file.fileWrappers,
              let manifest = children["project.json"]?.regularFileContents,
              let images = children["Frames"]?.fileWrappers else { throw CodecError.invalidProject }
        var decoded = try JSONDecoder().decode(GIFCore.Animation.self, from: manifest)
        guard (1...GIFCore.Animation.maximumDimension).contains(decoded.width),
              (1...GIFCore.Animation.maximumDimension).contains(decoded.height),
              (1...GIFCore.Animation.maximumDimension).contains(decoded.originalWidth),
              (1...GIFCore.Animation.maximumDimension).contains(decoded.originalHeight),
              decoded.fps.isFinite, (0.002...100).contains(decoded.fps),
              (0...65536).contains(decoded.plays),
              Set(decoded.frames.map(\.id)).count == decoded.frames.count else { throw CodecError.invalidProject }
        for index in decoded.frames.indices {
            let id = decoded.frames[index].id
            guard let data = images[id.uuidString + ".png"]?.regularFileContents else { throw CodecError.invalidProject }
            _ = try ImageCodec.image(data)
            decoded.frames[index].png = data
        }
        animation = decoded
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        var manifest = animation
        var images: [String: FileWrapper] = [:]
        for index in manifest.frames.indices {
            let frame = manifest.frames[index]
            images[frame.id.uuidString + ".png"] = FileWrapper(regularFileWithContents: frame.png)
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
