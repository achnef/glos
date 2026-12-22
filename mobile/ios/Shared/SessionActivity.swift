import ActivityKit
import AppIntents
import Foundation
import GlosCore

/// The Lock Screen / Dynamic Island indicator shown while the Glosay dictation session is on.
/// Shared by the app (which starts and ends it) and the widget extension (which draws it).
struct GlosSessionAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var ready: Bool
    }
}

/// "End" button on the indicator: ends the session without opening the app.
@available(iOS 17.0, *)
struct EndSessionIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "End Glosay session"
    static var description = IntentDescription("Turns off the Glosay microphone session.")

    func perform() async throws -> some IntentResult {
        // Runs in the app's process; the session listens for this signal.
        DarwinBus.post(DarwinBus.endSession)
        return .result()
    }
}
