import GlosCore
import SwiftUI

@main
struct GlosApp: App {
    @StateObject private var session = DictationSession.shared
    @State private var openedFromKeyboard = false

    var body: some Scene {
        WindowGroup {
            SetupView(openedFromKeyboard: $openedFromKeyboard)
                .environmentObject(session)
                .onOpenURL { url in
                    // The keyboard opens glos://session when the microphone isn't ready yet.
                    guard url.scheme == "glos" else { return }
                    session.start()
                    openedFromKeyboard = true
                }
        }
    }
}
