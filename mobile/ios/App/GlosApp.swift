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
                .tint(.primary) // actions are ink, like the other Glosay apps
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
    /// Empty until the person gives a name under "Your details".
    @Published var name = Account.shared.name
    @Published var entries = Store.shared.entries
    @Published var history = Store.shared.history
    @Published var syncing = false
    @Published var notes = Store.shared.notes
    /// Hides the tab bar while a note is open.
    @Published var editingNote = false
    private var notesSync: Task<Void, Never>?

    func reload() {
        signedIn = Account.shared.signedIn
        email = Account.shared.email
        name = Account.shared.name
        entries = Store.shared.entries
        history = Store.shared.history
        notes = Store.shared.notes
    }

    func saveNote(_ n: Note) {
        Store.shared.saveNote(n)
        notes = Store.shared.notes
        scheduleNotesSync()
    }

    func deleteNote(_ id: String) {
        Store.shared.deleteNote(id)
        notes = Store.shared.notes
        scheduleNotesSync()
    }

    /// Pushes note edits a moment after typing stops.
    private func scheduleNotesSync() {
        guard signedIn else { return }
        notesSync?.cancel()
        notesSync = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            try? await Account.shared.syncNotes()
            notes = Store.shared.notes
        }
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
