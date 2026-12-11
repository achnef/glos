import AVFoundation
import GlosCore
import SwiftUI

extension Color {
    static let glosGreen = Color(red: 15 / 255, green: 107 / 255, blue: 92 / 255)
    static let glosMint = Color(red: 76 / 255, green: 194 / 255, blue: 168 / 255)
    static let glosAmber = Color(red: 232 / 255, green: 163 / 255, blue: 61 / 255)
}

struct SetupView: View {
    @EnvironmentObject var session: DictationSession
    @Binding var openedFromKeyboard: Bool
    @Environment(\.scenePhase) private var phase

    @State private var code = Shared.code
    @State private var server = Shared.server
    @State private var language = Shared.language
    @State private var rewrite = Shared.rewrite
    @State private var micAllowed = DictationPermission.granted
    @State private var checkResult = ""
    @State private var checking = false
    @State private var showServer = false
    @State private var tryText = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                sessionCard
                if openedFromKeyboard && session.active { backHint }
                step(1, L("Dodaj klawiaturę", "Add the keyboard"),
                     L("Ustawienia → Głos → Klawiatury → włącz Głos.", "Settings → Głos → Keyboards → turn on Głos."),
                     done: false, button: L("Otwórz Ustawienia", "Open Settings"), action: openSettings)
                step(2, L("Zezwól na pełny dostęp", "Allow Full Access"),
                     L("W tym samym miejscu włącz „Zezwól na pełny dostęp”. Klawiatura potrzebuje go, by odebrać tekst z aplikacji Głos. Nie widzi tego, co piszesz na innych klawiaturach.",
                       "In the same place, turn on “Allow Full Access”. The keyboard needs it to receive text from the Głos app. It can’t see what you type on other keyboards."),
                     done: false, button: L("Otwórz Ustawienia", "Open Settings"), action: openSettings)
                step(3, L("Zezwól na mikrofon", "Allow the microphone"),
                     L("Głos słucha tylko wtedy, gdy trzymasz mikrofon na klawiaturze.", "Głos only listens while you hold the microphone on the keyboard."),
                     done: micAllowed, button: L("Zezwól", "Allow"), action: askMic)
                codeCard
                settingsCard
                tryCard
                Text(L("Twój głos przetwarza Głos Cloud na serwerach w UE (Mistral) i usuwa zaraz potem. Nic nie służy do trenowania modeli.",
                       "Your voice is processed by Głos Cloud on EU servers (Mistral) and deleted right after. Nothing is used to train models."))
                    .font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
        .onChange(of: phase) { p in if p == .active { micAllowed = DictationPermission.granted } }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 11).fill(Color.glosGreen).frame(width: 40, height: 40)
                    .overlay(HStack(spacing: 3) {
                        Capsule().frame(width: 4, height: 11); Capsule().frame(width: 4, height: 21); Capsule().frame(width: 4, height: 15)
                    }.foregroundStyle(Color(red: 0.86, green: 0.94, blue: 0.92)))
                Text("Głos").font(.system(size: 26, weight: .heavy))
            }
            Text(L("Mów w każdej aplikacji. Głos pisze.", "Speak in any app. Głos writes."))
                .font(.system(size: 30, weight: .heavy)).padding(.top, 8)
        }
    }

    private var sessionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle().fill(session.active ? Color.glosAmber : Color.secondary.opacity(0.4)).frame(width: 10, height: 10)
                Text(session.active ? L("Mikrofon gotowy", "Microphone ready") : L("Mikrofon wyłączony", "Microphone off"))
                    .font(.headline)
            }
            Text(session.active
                 ? L("Przejdź do dowolnej aplikacji i przytrzymaj mikrofon na klawiaturze Głos. Sesja wyłączy się po 10 minutach bez dyktowania.",
                     "Go to any app and hold the microphone on the Głos keyboard. The session turns off after 10 minutes without dictation.")
                 : L("iPhone nie pozwala klawiaturom używać mikrofonu, więc słucha aplikacja Głos. Włącz sesję, a potem wróć do pisania.",
                     "iPhone doesn’t let keyboards use the microphone, so the Głos app listens instead. Start a session, then go back to typing."))
                .font(.subheadline).foregroundStyle(.secondary)
            if let err = session.lastError { Text(err).font(.subheadline).foregroundStyle(.red) }
            Button(action: { session.active ? session.stop() : startSession() }) {
                Text(session.active ? L("Zakończ sesję", "End session") : L("Włącz mikrofon", "Start session"))
                    .font(.headline).frame(maxWidth: .infinity).frame(height: 50)
            }
            .buttonStyle(.borderedProminent).tint(session.active ? .primary : .glosGreen)
            .buttonBorderShape(.capsule)
        }
        .card()
    }

    private var backHint: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.uturn.left.circle.fill").font(.title2).foregroundStyle(Color.glosGreen)
            Text(L("Gotowe. Wróć do poprzedniej aplikacji: stuknij „◀” w lewym górnym rogu ekranu.",
                   "Ready. Go back to your previous app: tap “◀” in the top-left corner of the screen."))
                .font(.subheadline.weight(.semibold))
        }
        .card()
    }

    private func step(_ n: Int, _ title: String, _ text: String, done: Bool, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(done ? "✓" : "\(n)").font(.subheadline.bold()).foregroundStyle(.white)
                    .frame(width: 28, height: 28).background(Circle().fill(done ? Color.glosGreen : Color.primary))
                Text(title).font(.headline)
            }
            Text(text).font(.subheadline).foregroundStyle(.secondary)
            if !done {
                Button(button, action: action).buttonStyle(.borderedProminent).tint(.glosGreen).buttonBorderShape(.capsule)
            }
        }
        .card()
    }

    private var codeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(code.isEmpty ? "4" : "✓").font(.subheadline.bold()).foregroundStyle(.white)
                    .frame(width: 28, height: 28).background(Circle().fill(code.isEmpty ? Color.primary : Color.glosGreen))
                Text(L("Dodaj kod dostępu", "Add your access code")).font(.headline)
            }
            Text(L("Dostałeś go razem z zaproszeniem do bety.", "You received it with your beta invitation."))
                .font(.subheadline).foregroundStyle(.secondary)
            TextField(L("Kod dostępu", "Access code"), text: $code)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(12).background(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.35)))
                .onChange(of: code) { v in Shared.code = v }
            HStack {
                Button(L("Sprawdź", "Check"), action: check).buttonStyle(.borderedProminent).tint(.glosGreen)
                    .buttonBorderShape(.capsule).disabled(checking)
                Text(checkResult).font(.subheadline).foregroundStyle(.secondary)
            }
            DisclosureGroup(L("Adres serwera", "Server address"), isExpanded: $showServer) {
                TextField("https://…/v1", text: $server)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .padding(12).background(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.35)))
                    .onChange(of: server) { v in Shared.server = v }
            }
            .font(.subheadline).tint(.glosGreen)
        }
        .card()
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Ustawienia", "Settings")).font(.headline)
            Picker(L("Mówię", "I speak"), selection: $language) {
                Text(L("PL + EN", "PL + EN")).tag("auto")
                Text(L("Polski", "Polish")).tag("pl")
                Text(L("Angielski", "English")).tag("en")
            }
            .pickerStyle(.segmented)
            .onChange(of: language) { v in Shared.language = v }
            Toggle(L("Dopasuj styl do pola tekstu", "Match the style of the field"), isOn: $rewrite)
                .tint(.glosGreen)
                .onChange(of: rewrite) { v in Shared.rewrite = v }
            Text(L("Krótko w wiadomościach, uprzejmie w mailach. Wyłączone: tylko interpunkcja.",
                   "Short in messages, polite in email. Off: punctuation only."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .card()
    }

    private var tryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Wypróbuj tutaj", "Try it here")).font(.headline)
            TextField(L("Stuknij, przełącz na Głos (🌐) i przytrzymaj mikrofon", "Tap, switch to Głos (🌐) and hold the microphone"),
                      text: $tryText, axis: .vertical)
                .lineLimit(3...8)
                .padding(12).background(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.35)))
        }
        .card()
    }

    private func startSession() {
        if !DictationPermission.granted {
            DictationPermission.request { ok in
                micAllowed = ok
                if ok { session.start() }
            }
        } else {
            session.start()
        }
    }

    private func askMic() {
        DictationPermission.request { ok in micAllowed = ok; if !ok { openSettings() } }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    private func check() {
        checking = true
        checkResult = L("Sprawdzam…", "Checking…")
        let client = CloudClient(server: Shared.server, code: Shared.code)
        Task {
            let msg: String
            do {
                msg = L("Działa · ", "Works · ") + (try await client.check())
            } catch let e as CloudError {
                switch e.kind {
                case .noCode: msg = L("Najpierw wpisz kod", "Enter the code first")
                case .badCode: msg = L("Ten kod nie działa", "This code is not accepted")
                case .network: msg = L("Brak połączenia", "No connection")
                default: msg = L("Serwer nie odpowiedział", "The server didn’t respond")
                }
            } catch {
                msg = L("Serwer nie odpowiedział", "The server didn’t respond")
            }
            checkResult = msg
            checking = false
        }
    }
}

enum DictationPermission {
    static var granted: Bool { AVAudioSession.sharedInstance().recordPermission == .granted }

    static func request(_ done: @escaping (Bool) -> Void) {
        AVAudioSession.sharedInstance().requestRecordPermission { ok in DispatchQueue.main.async { done(ok) } }
    }
}

private struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }
}

extension View {
    func card() -> some View { modifier(CardStyle()) }
}
