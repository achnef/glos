import SwiftUI
import GlosCore

/// First name, last name and date of birth. All optional, saved to the account.
struct DetailsView: View {
    @EnvironmentObject var model: AppModel
    @State private var firstName = ""
    @State private var lastName = ""
    @State private var hasBirthday = false
    @State private var birthday = Calendar(identifier: .gregorian).date(byAdding: .year, value: -30, to: Date()) ?? Date()
    @State private var loaded = false
    @State private var busy = false
    @State private var message = ""
    @State private var failed = false

    /// YYYY-MM-DD in the phone's own time zone, so the day never shifts.
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var body: some View {
        Form {
            Section {
                TextField(L("Imię", "First name"), text: $firstName).textContentType(.givenName)
                TextField(L("Nazwisko", "Last name"), text: $lastName).textContentType(.familyName)
                Toggle(L("Data urodzenia", "Date of birth"), isOn: $hasBirthday)
                if hasBirthday {
                    DatePicker(L("Data urodzenia", "Date of birth"), selection: $birthday, in: ...Date(), displayedComponents: .date)
                        .labelsHidden()
                }
            } footer: {
                Text(L("Wszystko opcjonalne.", "All optional."))
            }
            .disabled(!loaded || busy)
            Section {
                Button(L("Zapisz", "Save")) { Task { await save() } }.disabled(!loaded || busy)
                if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(failed ? Color.red : Color.secondary) }
            }
        }
        .roomForTabBar()
        .navigationTitle(L("Twoje dane", "Your details"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if !loaded { await load() } }
    }

    private func load() async {
        do {
            let p = try await Account.shared.profile()
            firstName = p.firstName
            lastName = p.lastName
            if let d = Self.day.date(from: p.birthday) { birthday = d; hasBirthday = true }
            loaded = true // until then saving would overwrite the details with empty fields
        } catch {
            show(L("Coś poszło nie tak. Spróbuj ponownie.", "Something went wrong. Try again."), failed: true)
        }
    }

    private func save() async {
        busy = true
        defer { busy = false }
        do {
            try await Account.shared.saveProfile(Profile(firstName: firstName, lastName: lastName, birthday: hasBirthday ? Self.day.string(from: birthday) : ""))
            model.name = Account.shared.name
            show(L("Zapisano.", "Saved."), failed: false)
        } catch ProfileError.badBirthday {
            show(L("Sprawdź datę urodzenia.", "Check the date of birth."), failed: true)
        } catch ProfileError.tooYoung {
            show(L("Głosay jest dla osób od 16 lat.", "Glosay is for people aged 16 and over."), failed: true)
        } catch {
            show(L("Coś poszło nie tak. Spróbuj ponownie.", "Something went wrong. Try again."), failed: true)
        }
    }

    private func show(_ text: String, failed: Bool) { message = text; self.failed = failed }
}
