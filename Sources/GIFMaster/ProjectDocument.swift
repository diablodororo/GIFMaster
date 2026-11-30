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
        animation = try ProjectArchive.read(configuration.file)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try ProjectArchive.write(animation)
    }
}
