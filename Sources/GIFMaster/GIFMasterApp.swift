import SwiftUI
import AppKit

final class GIFMasterAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        NSDocumentController.shared.newDocument(nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct GIFMasterApp: App {
    @NSApplicationDelegateAdaptor(GIFMasterAppDelegate.self) private var appDelegate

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
