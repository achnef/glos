import GlosCore
import SwiftUI

@main
struct GlosApp: App {
    @StateObject private var session = DictationSession.shared
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(session)
                .environmentObject(model)
                .tint(.glosBlue)
                .onOpenURL { url in
                    guard url.scheme == "glos" else { return }
                    if url.host == "auth" {
                        // Website login (Google, Apple, email) hands the session back here.
                        Task { await Account.shared.handle(url: url); await model.sync() }
                    } else {
                        // The keyboard opens glos://session when the microphone isn't ready yet.
                        session.start()
                        model.openedFromKeyboard = true
                    }
                }
        }
    }
}

/// App-wide state the screens share.
@MainActor
final class AppModel: ObservableObject {
    @Published var openedFromKeyboard = false
    @Published var signedIn = Account.shared.signedIn
    @Published var email = Account.shared.email
    @Published var entries = Store.shared.entries
    @Published var history = Store.shared.history
    @Published var syncing = false

    func reload() {
        signedIn = Account.shared.signedIn
        email = Account.shared.email
        entries = Store.shared.entries
        history = Store.shared.history
    }

    func sync() async {
        syncing = true
        try? await Account.shared.sync()
        syncing = false
        reload()
    }

    func add(_ e: Entry) {
        Store.shared.setEntries(Store.shared.entries + [e])
        reload()
        Task { await sync() }
    }

    func remove(_ e: Entry) {
        Store.shared.setEntries(Store.shared.entries.filter { $0.id != e.id })
        reload()
        Task { await Account.shared.deleteRemote(e) }
    }

    func pushSettings() { Task { try? await Account.shared.pushSettings() } }

    func signOut() { Account.shared.signOut(); reload() }
}
