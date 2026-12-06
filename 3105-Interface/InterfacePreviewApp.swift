import SwiftUI

@main
struct InterfacePreviewApp: App {
    var body: some Scene {
        WindowGroup {
            InterfacePreviewView()
                .preferredColorScheme(.dark)
                .tint(InterfacePreviewTheme.neon)
        }
    }
}
