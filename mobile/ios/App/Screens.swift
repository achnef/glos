import AVFoundation
import AuthenticationServices
import CryptoKit
import GlosCore
import SwiftUI

extension Color {
    static let glosBlue = Color(red: 51 / 255, green: 85 / 255, blue: 255 / 255)
    static let glosDeep = Color(red: 31 / 255, green: 51 / 255, blue: 184 / 255)
    static let glosAccent = Color(red: 142 / 255, green: 160 / 255, blue: 255 / 255)
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView {
            HomeView().tabItem { Label(L("Start", "Home"), systemImage: "waveform") }
            WordsView().tabItem { Label(L("Słownik", "Dictionary"), systemImage: "character.book.closed") }
            StylesView().tabItem { Label(L("Style", "Styles"), systemImage: "textformat") }
            SettingsView().tabItem { Label(L("Ustawienia", "Settings"), systemImage: "gearshape") }
        }
        .onChange(of: phase) { p in
            if p == .active { model.reload(); if model.signedIn { Task { await model.sync() } } }
        }
    }
}

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject var session: DictationSession
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @State private var micAllowed = DictationPermission.granted
    @State private var login = false

    private var stats: Stats { StatsCalc.compute(model.history) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    sessionCard
                    if model.openedFromKeyboard && session.active { backHint }
                    if !(model.signedIn || !Shared.code.isEmpty) || !micAllowed { setupCard }
                    StatsHero(stats: stats)
                    historySection
                }
                .padding(16)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Głos")
            .searchable(text: $query, prompt: L("Szukaj w historii", "Search history"))
            .onChange(of: session.historyVersion) { _ in model.reload() }
            .sheet(isPresented: $login) { LoginSheet() }
        }
    }

    private var sessionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Circle().fill(session.active ? Color.glosAccent : Color.secondary.opacity(0.35)).frame(width: 10, height: 10)
                Text(session.active ? L("Mikrofon gotowy", "Microphone ready") : L("Mikrofon wyłączony", "Microphone off")).font(.headline)
                Spacer()
                if session.busy { ProgressView() }
            }
            Text(session.active
                 ? L("Przejdź do dowolnej aplikacji i przytrzymaj mikrofon na klawiaturze Głos.", "Go to any app and hold the microphone on the Głos keyboard.")
                 : L("iPhone nie pozwala klawiaturom używać mikrofonu, więc słucha aplikacja Głos.", "iPhone doesn’t let keyboards use the microphone, so the Głos app listens."))
                .font(.subheadline).foregroundStyle(.secondary)
            if let err = session.lastError { Text(err).font(.subheadline).foregroundStyle(.red) }
            Button { session.active ? session.stop() : start() } label: {
                Text(session.active ? L("Zakończ sesję", "End session") : L("Włącz mikrofon", "Start session"))
                    .font(.headline).frame(maxWidth: .infinity).frame(height: 50)
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            .tint(session.active ? .primary : .glosBlue)
        }
        .card()
    }

    private var backHint: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.uturn.left.circle.fill").font(.title2).foregroundStyle(Color.glosBlue)
            Text(L("Gotowe. Wróć do poprzedniej aplikacji: stuknij „◀” w lewym górnym rogu.", "Ready. Go back to your previous app: tap “◀” in the top-left corner."))
                .font(.subheadline.weight(.semibold))
        }
        .card()
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Dokończ konfigurację", "Finish setup")).font(.headline)
            SetupRow(n: 1, title: L("Dodaj klawiaturę i pełny dostęp", "Add the keyboard and Full Access"),
                     sub: L("Ustawienia → Głos → Klawiatury", "Settings → Głos → Keyboards"), done: false, action: L("Otwórz", "Open")) {
                if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
            }
            SetupRow(n: 2, title: L("Zezwól na mikrofon", "Allow the microphone"), sub: L("Tylko gdy trzymasz mikrofon", "Only while you hold the mic"),
                     done: micAllowed, action: L("Zezwól", "Allow")) {
                DictationPermission.request { micAllowed = $0 }
            }
            SetupRow(n: 3, title: L("Zaloguj się", "Sign in"), sub: L("Jedno konto na wszystkich urządzeniach", "One account on all your devices"),
                     done: model.signedIn || !Shared.code.isEmpty, action: L("Zaloguj", "Sign in")) { login = true }
        }
        .card()
    }

    private var historySection: some View {
        let items = model.history.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("Historia", "History")).font(.title3.bold())
                Spacer()
                Text("\(model.history.count)").foregroundStyle(.secondary)
            }
            .padding(.top, 8)
            if items.isEmpty {
                Text(L("Tu pojawi się wszystko, co podyktujesz. Historia zostaje tylko na tym telefonie.",
                       "Everything you dictate shows up here. History stays on this phone only."))
                    .font(.subheadline).foregroundStyle(.secondary).card()
            }
            ForEach(items) { h in HistoryRow(item: h) }
        }
    }

    private func start() {
        if DictationPermission.granted { session.start() } else {
            DictationPermission.request { ok in micAllowed = ok; if ok { session.start() } }
        }
    }
}

struct SetupRow: View {
    let n: Int, title: String, sub: String, done: Bool, action: String
    let tap: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(done ? Color.glosBlue : Color.primary).frame(width: 28, height: 28)
                if done { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) }
                else { Text("\(n)").font(.subheadline.bold()).foregroundStyle(Color(.systemBackground)) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(sub).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !done { Button(action, action: tap).buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small) }
        }
    }
}

struct StatsHero: View {
    let stats: Stats
    @State private var appeared = false

    var body: some View {
        let maxDay = max(stats.days.max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 6) {
            Text(L("W tym tygodniu", "This week")).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(stats.weekWords)").font(.system(size: 46, weight: .bold)).foregroundStyle(.white)
                    .contentTransition(.numericText())
                Text(L("słów", "words")).font(.title3).foregroundStyle(.white.opacity(0.85))
            }
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(0..<7, id: \.self) { i in
                    let v = stats.days[i]
                    RoundedRectangle(cornerRadius: 6)
                        .fill(i == 6 ? Color.white : Color.white.opacity(0.45))
                        .frame(height: appeared ? max(5, 64 * CGFloat(v) / CGFloat(maxDay)) : 5)
                        .frame(maxWidth: .infinity)
                        .animation(.spring(response: 0.6, dampingFraction: 0.75).delay(Double(i) * 0.05), value: appeared)
                }
            }
            .frame(height: 70, alignment: .bottom)
            .padding(.top, 6)
            HStack(spacing: 10) {
                mini("\(stats.savedMinutes) min", L("zaoszczędzone", "saved"))
                mini(stats.wpm > 0 ? "\(stats.wpm)" : "–", L("słów/min", "words/min"))
                mini("\(stats.streak)", L("dni z rzędu", "day streak"))
            }
            .padding(.top, 10)
        }
        .padding(22)
        .background(LinearGradient(colors: [.glosBlue, .glosDeep], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .onAppear { appeared = true }
    }

    private func mini(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline).foregroundStyle(.white)
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct HistoryRow: View {
    @EnvironmentObject var model: AppModel
    let item: HistoryItem
    @State private var open = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(Date(timeIntervalSince1970: item.ts), format: .dateTime.day().month().hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(item.words) " + L("sł.", "w")).font(.caption).foregroundStyle(.secondary)
            }
            Text(item.text).lineLimit(open ? nil : 2)
            if open {
                HStack {
                    Button(copied ? L("Skopiowano", "Copied") : L("Kopiuj", "Copy")) { UIPasteboard.general.string = item.text; copied = true }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule)
                    Button(role: .destructive) { Store.shared.deleteHistory(item.ts); model.reload() } label: { Text(L("Usuń", "Delete")) }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } }
        .card()
    }
}

// MARK: - Dictionary

struct WordsView: View {
    @EnvironmentObject var model: AppModel
    @State private var kind: Entry.Kind = .word
    @State private var adding = false
    @State private var a = ""
    @State private var b = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("", selection: $kind) {
                        Text(L("Słowa", "Words")).tag(Entry.Kind.word)
                        Text(L("Zamiany", "Replace")).tag(Entry.Kind.replace)
                        Text(L("Fragmenty", "Snippets")).tag(Entry.Kind.snippet)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    Text(hint).font(.subheadline).foregroundStyle(.secondary).listRowBackground(Color.clear)
                }
                Section {
                    let list = model.entries.filter { $0.kind == kind }
                    if list.isEmpty { Text(L("Nic tu jeszcze nie ma. Dodaj pierwszą pozycję przyciskiem +.", "Nothing here yet. Add your first entry with +.")).foregroundStyle(.secondary) }
                    ForEach(list) { e in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.source).font(.body.weight(.semibold))
                            if !e.target.isEmpty { Text("→ " + e.target).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                        }
                    }
                    .onDelete { idx in idx.map { list[$0] }.forEach(model.remove) }
                }
            }
            .navigationTitle(L("Słownik", "Dictionary"))
            .toolbar { Button { a = ""; b = ""; adding = true } label: { Image(systemName: "plus.circle.fill").font(.title2) } }
            .refreshable { await model.sync() }
            .alert(L("Dodaj", "Add"), isPresented: $adding) {
                TextField(kind == .word ? L("Słowo lub nazwa", "Word or name") : kind == .replace ? L("Gdy usłyszysz", "When you hear") : L("Gdy powiem", "When I say"), text: $a)
                if kind != .word { TextField(kind == .replace ? L("Napisz", "Write") : L("Wstaw tekst", "Insert text"), text: $b) }
                Button(L("Dodaj", "Add")) {
                    let s = a.trimmingCharacters(in: .whitespaces), t = b.trimmingCharacters(in: .whitespaces)
                    if !s.isEmpty && (kind == .word || !t.isEmpty) { model.add(Entry(kind: kind, source: s, target: kind == .word ? "" : t)) }
                }
                Button(L("Anuluj", "Cancel"), role: .cancel) {}
            }
        }
    }

    private var hint: String {
        switch kind {
        case .word: return L("Imiona, nazwy i terminy. Głos zapisze je poprawnie i odmieni: Kowalczyk → Kowalczyka.", "Names, brands and terms. Głos spells them right in every form.")
        case .replace: return L("Gdy Głos usłyszy pierwsze, wpisze drugie. Np. „glos” → „Głos”.", "When Głos hears the first, it writes the second.")
        case .snippet: return L("Powiedz krótką frazę, a Głos wstawi cały tekst. Np. „mój adres”.", "Say a short phrase and Głos inserts the full text.")
        }
    }
}

// MARK: - Styles

struct StylesView: View {
    @EnvironmentObject var model: AppModel
    @State private var rewrite = Shared.rewrite

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(isOn: $rewrite) {
                        VStack(alignment: .leading) {
                            Text(L("Dopasuj styl", "Match the style")).font(.headline)
                            Text(L("Wyłączone: tylko interpunkcja i usuwanie „yyy”.", "Off: punctuation and filler removal only.")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .card()
                    .onChange(of: rewrite) { v in Shared.rewrite = v; model.pushSettings() }
                    if rewrite {
                        ToneCard(key: "chat", title: L("Wiadomości", "Messages"), apps: L("Pola z przyciskiem „Wyślij”", "Fields with a Send button"))
                        ToneCard(key: "email", title: L("E-mail", "Email"), apps: "Mail, Gmail, Outlook")
                        ToneCard(key: "other", title: L("Inne", "Other"), apps: L("Notatki, dokumenty", "Notes, documents"))
                    }
                }
                .padding(16)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(L("Style", "Styles"))
        }
    }
}

struct ToneCard: View {
    @EnvironmentObject var model: AppModel
    let key: String, title: String, apps: String
    @State private var tone = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Text(apps).font(.caption).foregroundStyle(.secondary)
            Picker("", selection: $tone) {
                Text(L("Formalnie", "Formal")).tag("formal")
                Text(L("Swobodnie", "Casual")).tag("casual")
                Text(L("Luźno", "Very casual")).tag("very_casual")
            }
            .pickerStyle(.segmented)
            Text(sample)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.glosBlue.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .animation(.easeInOut, value: tone)
        }
        .card()
        .onAppear { tone = Shared.tone(key) }
        .onChange(of: tone) { v in if !v.isEmpty && v != Shared.tone(key) { Shared.setTone(key, v); model.pushSettings() } }
    }

    private var sample: String {
        switch tone {
        case "formal": return key == "email" ? L("Dzień dobry,\nprzesyłam fakturę za grudzień. Termin płatności: 14 dni.\nPozdrawiam", "Hello Anna,\nplease find the December invoice attached. Payment is due in 14 days.\nBest regards")
            : L("Będę za piętnaście minut. Proszę zacząć beze mnie.", "I will be there in fifteen minutes. Please start without me.")
        case "very_casual": return L("będę za 15 min, zaczynajcie bez mnie", "be there in 15, start without me")
        default: return key == "email" ? L("Cześć Aniu,\nwysyłam fakturę za grudzień. Termin: 14 dni.\nDzięki!", "Hi Anna,\nhere’s the December invoice. Due in 14 days.\nThanks!")
            : L("Będę za 15 minut, zaczynajcie beze mnie", "I’ll be there in 15 minutes, start without me")
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openURL) private var openURL
    @State private var login = false
    @State private var language = Shared.language
    @State private var saveHistory = Shared.saveHistory
    @State private var code = Shared.code
    @State private var server = Shared.server
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            Form {
                Section(L("Konto", "Account")) {
                    if model.signedIn {
                        LabeledContent(L("Zalogowano", "Signed in"), value: model.email)
                        Button(model.syncing ? L("Synchronizuję…", "Syncing…") : L("Synchronizuj teraz", "Sync now")) { Task { await model.sync() } }
                        Button(L("Zarządzaj kontem w przeglądarce", "Manage account online")) { if let u = Account.shared.accountPageURL { openURL(u) } }
                        Button(L("Wyloguj", "Sign out"), role: .destructive) { model.signOut() }
                    } else {
                        Button(L("Zaloguj się lub utwórz konto", "Sign in or create an account")) { login = true }
                    }
                }
                Section(L("Mówię", "I speak")) {
                    Picker("", selection: $language) {
                        Text("PL + EN").tag("auto")
                        Text(L("Polski", "Polish")).tag("pl")
                        Text(L("Angielski", "English")).tag("en")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: language) { v in Shared.language = v; model.pushSettings() }
                }
                Section {
                    Toggle(L("Zapisuj historię na telefonie", "Keep history on this phone"), isOn: $saveHistory)
                        .onChange(of: saveHistory) { Shared.saveHistory = $0 }
                    Button(L("Wyczyść historię", "Clear history"), role: .destructive) { confirmClear = true }
                } header: { Text(L("Prywatność", "Privacy")) } footer: {
                    Text(L("Twój głos przetwarza Głos Cloud na serwerach w UE (Mistral) i usuwa zaraz potem. Nic nie służy do trenowania modeli.",
                           "Your voice is processed by Głos Cloud on EU servers (Mistral) and deleted right after. Nothing is used to train models."))
                }
                Section(L("Kod bety i serwer", "Beta code and server")) {
                    TextField(L("Kod dostępu (opcjonalnie)", "Access code (optional)"), text: $code)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onChange(of: code) { Shared.code = $0 }
                    TextField("https://…/v1", text: $server)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .onChange(of: server) { Shared.server = $0 }
                }
            }
            .navigationTitle(L("Ustawienia", "Settings"))
            .sheet(isPresented: $login) { LoginSheet() }
            .confirmationDialog(L("Wyczyścić historię?", "Clear history?"), isPresented: $confirmClear, titleVisibility: .visible) {
                Button(L("Wyczyść", "Clear"), role: .destructive) { Store.shared.clearHistory(); model.reload() }
            }
        }
    }
}

// MARK: - Sign in

struct LoginSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var mode = 0
    @State private var email = ""
    @State private var password = ""
    @State private var codeSent = false
    @State private var busy = false
    @State private var message = ""
    @State private var good = false
    @State private var appleNonce = ""
    @Environment(\.colorScheme) private var colorScheme

    private static func nonce() -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        return String((0..<32).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }
    private static func sha256(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private var emailOK: Bool { email.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]{2,}$"#, options: .regularExpression) != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SignInWithAppleButton(.continue) { req in
                        let n = Self.nonce()
                        appleNonce = n
                        req.requestedScopes = [.email]
                        req.nonce = Self.sha256(n)
                    } onCompletion: { result in
                        guard case .success(let a) = result,
                              let c = a.credential as? ASAuthorizationAppleIDCredential,
                              let t = c.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else {
                            if case .failure(let e) = result, (e as? ASAuthorizationError)?.code == .canceled { return }
                            message = L("Logowanie przez Apple nie powiodło się.", "Sign in with Apple failed."); good = false
                            return
                        }
                        let n = appleNonce
                        run { try await Account.shared.signInWithApple(idToken: t, nonce: n) }
                    }
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(height: 44)
                    Button { web("google") } label: { Label(L("Kontynuuj z Google", "Continue with Google"), systemImage: "globe") }
                }
                Section {
                    Picker("", selection: $mode) {
                        Text(L("Hasło", "Password")).tag(0)
                        Text(L("Link e-mail", "Email link")).tag(1)
                    }
                    .pickerStyle(.segmented)
                    TextField("E-mail", text: $email).keyboardType(.emailAddress).textContentType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if mode == 0 {
                        SecureField(L("Hasło (min. 8 znaków)", "Password (8+ characters)"), text: $password).textContentType(.password)
                    } else if codeSent {
                        Text(L("Kliknij link w e-mailu (na dowolnym urządzeniu). Głos zaloguje Cię sam.", "Tap the link in the email (on any device). Głos signs you in by itself."))
                            .font(.footnote).foregroundStyle(.secondary)
                            .task {
                                // Signs in by itself as soon as the link is tapped.
                                while !Task.isCancelled {
                                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                                    if (try? await Account.shared.verifyCode(email: email.trimmed)) != nil { await model.sync(); dismiss(); break }
                                }
                            }
                    }
                    if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(good ? .green : .red) }
                }
                Section {
                    Button(primaryTitle) { primary() }.disabled(!canSubmit || busy)
                    if mode == 0 {
                        Button(L("Utwórz konto", "Create account")) {
                            run { try await Account.shared.signUp(email: email.trimmed, password: password) }
                        }.disabled(!emailOK || password.count < 8 || busy)
                    }
                }
            }
            .navigationTitle(L("Zaloguj się", "Sign in"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Anuluj", "Cancel")) { dismiss() } } }
            .overlay { if busy { ProgressView() } }
        }
    }

    private var canSubmit: Bool { emailOK && (mode == 0 ? password.count >= 8 : true) }
    private var primaryTitle: String { mode == 1 ? (codeSent ? L("Sprawdź", "Check") : L("Wyślij link", "Send link")) : L("Zaloguj się", "Sign in") }

    private func primary() {
        if mode == 0 { run { try await Account.shared.signIn(email: email.trimmed, password: password) } }
        else if !codeSent {
            run(close: false) {
                try await Account.shared.sendCode(email: email.trimmed)
                codeSent = true
                good = true
                message = L("Wysłaliśmy link na Twój e-mail.", "We sent a link to your email.")
            }
        } else { run { try await Account.shared.verifyCode(email: email.trimmed) } }
    }

    private func web(_ provider: String) {
        if let u = Account.shared.webLoginURL(provider: provider) { openURL(u); dismiss() }
    }

    private func run(close: Bool = true, _ work: @escaping () async throws -> Void) {
        busy = true; message = ""
        Task {
            do {
                try await work()
                if close { await model.sync(); dismiss() }
            } catch let e as AuthError {
                good = e.kind == .confirmEmail
                message = text(for: e.kind)
            } catch {
                good = false
                message = L("Coś poszło nie tak. Spróbuj ponownie.", "Something went wrong. Try again.")
            }
            busy = false
        }
    }

    private func text(for kind: AuthError.Kind) -> String {
        switch kind {
        case .wrongLogin: return L("Nieprawidłowy e-mail lub hasło.", "Wrong email or password.")
        case .exists: return L("Konto z tym e-mailem już istnieje. Zaloguj się.", "An account with this email exists. Sign in instead.")
        case .confirmEmail: return L("Sprawdź e-mail i kliknij link, aby potwierdzić konto. Potem zaloguj się.", "Check your email and tap the link to confirm, then sign in.")
        case .badCode: return L("Jeszcze nie. Kliknij link w e-mailu.", "Not yet. Tap the link in the email.")
        case .notConfigured: return L("Konta nie są jeszcze włączone.", "Accounts aren't switched on yet.")
        case .network: return L("Brak połączenia.", "No connection.")
        case .other: return L("Coś poszło nie tak. Spróbuj ponownie.", "Something went wrong. Try again.")
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - Shared bits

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
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

extension View {
    func card() -> some View { modifier(CardStyle()) }
}
