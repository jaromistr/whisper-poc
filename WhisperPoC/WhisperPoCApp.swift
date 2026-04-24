import SwiftUI

@main
struct WhisperPoCApp: App {
    var body: some Scene {
        WindowGroup("WhisperPoC") {
            ContentView()
                .frame(minWidth: 520, minHeight: 420)
        }
        .windowResizability(.contentSize)
    }
}
