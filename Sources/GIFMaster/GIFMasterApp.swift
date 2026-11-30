import SwiftUI

@main
struct GIFMasterApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: ProjectDocument()) { file in
            EditorView(document: file.$document)
                .frame(minWidth: 800, minHeight: 620)
                .tint(Color(red: 0.06, green: 0.46, blue: 0.43))
        }
        .defaultSize(width: 1120, height: 800)
        Settings { AISettingsView() }
    }
}
