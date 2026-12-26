import GlosCore
import SwiftUI

// MARK: - Scratchpad: notes you can type or dictate, with AI clean-up, synced to your account.

struct ScratchpadView: View {
    @EnvironmentObject var model: AppModel
    @State private var path: [String] = []
    @State private var dictateInto: String?
    @State private var spin = false

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                ScreenHeader(title: L("Notatki", "Notes")) {
                    if model.signedIn {
                        CircleButton(systemName: "arrow.clockwise") {
                            withAnimation(.linear(duration: 0.6)) { spin.toggle() }
                            Task { await model.sync() }
                        }
                        .rotationEffect(.degrees(spin ? 360 : 0))
                    }
                    CircleButton(systemName: "plus") { open(dictate: false) }
                }
                if model.notes.isEmpty {
                    empty
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(model.notes) { n in
                                NavigationLink(value: n.id) { NoteCard(note: n) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button { UIPasteboard.general.string = n.text } label: { Label(L("Kopiuj", "Copy"), systemImage: "doc.on.doc") }
                                        ShareLink(item: n.text) { Label(L("Udostępnij", "Share"), systemImage: "square.and.arrow.up") }
                                        Button(role: .destructive) { model.deleteNote(n.id) } label: { Label(L("Usuń", "Delete"), systemImage: "trash") }
                                    }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 6)
                        // Clears the tab pill (96) and the mic button above it, so the last note can scroll free.
                        .padding(.bottom, 96 + 84)
                        .frame(maxWidth: 760)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Button { open(dictate: true) } label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Color(.systemBackground))
                        .frame(width: 64, height: 64)
                        .background(Color.primary, in: Circle())
                        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
                }
                .accessibilityLabel(L("Nowa notatka głosowa", "New voice note"))
                // The tab pill floats over this screen without moving it up (the list clears it with 96 too),
                // so the button sits above the pill instead of behind it.
                .padding(.trailing, 20)
                .padding(.bottom, 96)
            }
            .background(Color.paper.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                NoteEditor(noteId: id, startDictating: dictateInto == id)
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "note.text")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(.secondary)
            Text(L("Nie masz jeszcze notatek", "Your notes will appear here")).font(.display(28))
            Text(L("Stuknij +, żeby pisać, albo mikrofon, żeby mówić.", "Tap + to type, or the mic to speak."))
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity)
    }

    private func open(dictate: Bool) {
        let id = UUID().uuidString
        dictateInto = dictate ? id : nil
        path.append(id)
    }
}

struct NoteCard: View {
    let note: Note
    var body: some View {
        let rest = note.text.split(whereSeparator: \.isNewline).dropFirst().joined(separator: " ")
        VStack(alignment: .leading, spacing: 6) {
            Text(note.title.isEmpty ? L("Nowa notatka", "New note") : note.title)
                .font(.headline).lineLimit(1)
            if !rest.isEmpty {
                Text(rest).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            Text(Date(timeIntervalSince1970: note.updated), format: .relative(presentation: .named))
                .font(.caption).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Color.sheet, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
    }
}

struct NoteEditor: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var session: DictationSession
    @Environment(\.dismiss) private var dismiss
    let noteId: String
    var startDictating = false

    @State private var text = ""
    @State private var loaded = false
    @State private var listening = false
    @State private var working: String?
    @State private var undoText: String?
    @State private var message: String?
    @State private var level: CGFloat = 0
    @FocusState private var focused: Bool
    private let tick = Timer.publish(every: 0.07, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack(alignment: .bottom) {
            TextEditor(text: $text)
                .focused($focused)
                .font(.system(size: 18))
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 14)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(L("Pisz albo stuknij mikrofon i mów…", "Type, or tap the mic and talk…"))
                            .font(.system(size: 18)).foregroundStyle(.tertiary)
                            .padding(.horizontal, 19).padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.bottom, 92)
            bottomBar
        }
        .background(Color.paper.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                aiMenu
                Menu {
                    Button { UIPasteboard.general.string = text } label: { Label(L("Kopiuj wszystko", "Copy all"), systemImage: "doc.on.doc") }
                    ShareLink(item: text) { Label(L("Udostępnij", "Share"), systemImage: "square.and.arrow.up") }
                    Button(role: .destructive) { model.deleteNote(noteId); text = ""; dismiss() } label: { Label(L("Usuń notatkę", "Delete note"), systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .onAppear {
            model.editingNote = true
            guard !loaded else { return }
            loaded = true
            text = Store.shared.notes.first { $0.id == noteId }?.text ?? ""
            if startDictating { startListening() } else if text.isEmpty { focused = true }
        }
        .onDisappear {
            model.editingNote = false
            if listening { session.cancelHere(); listening = false }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if Store.shared.allNotes.contains(where: { $0.id == noteId && !$0.deleted }) { model.deleteNote(noteId) }
            }
        }
        .onChange(of: text) { _ in save() }
        .onReceive(tick) { _ in
            guard listening else { return }
            level = level * 0.35 + min(1, CGFloat(Shared.level)) * 0.65
        }
    }

    // MARK: bottom bar

    @ViewBuilder private var bottomBar: some View {
        VStack(spacing: 8) {
            if let message {
                Text(message).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .transition(.opacity)
            }
            HStack(spacing: 12) {
                if listening {
                    Button(L("Anuluj", "Cancel")) { cancelListening() }
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 20)
                        .frame(height: 48)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                    Spacer()
                    Button { finishListening() } label: { ListeningG(level: level) }
                        .accessibilityLabel(L("Gotowe", "Done"))
                } else if let working {
                    ProgressView()
                    Text(working).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                } else {
                    if undoText != nil {
                        Button {
                            if let u = undoText { text = u }
                            undoText = nil
                        } label: {
                            Label(L("Cofnij AI", "Undo AI"), systemImage: "arrow.uturn.backward")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    round("mic.fill", primary: true) { startListening() }
                        .accessibilityLabel(L("Dyktuj", "Dictate"))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 72)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.06)))
            .shadow(color: .black.opacity(0.08), radius: 16, y: 6)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .animation(.easeInOut(duration: 0.18), value: listening)
        .animation(.easeInOut(duration: 0.18), value: working)
    }

    private func round(_ icon: String, primary: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(primary ? Color(.systemBackground) : Color.primary)
                .frame(width: 52, height: 52)
                .background(primary ? Color.primary : Color.primary.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
    }

    // MARK: AI

    private var aiMenu: some View {
        Menu {
            Button { ai(L("Porządkuję…", "Tidying…"), Self.tidy) } label: { Label(L("Uporządkuj", "Tidy up"), systemImage: "wand.and.stars") }
            Button { ai(L("Robię listę…", "Making a list…"), Self.bullets) } label: { Label(L("Lista punktów", "Bullet points"), systemImage: "list.bullet") }
            Button { ai(L("Streszczam…", "Summarizing…"), Self.summary) } label: { Label(L("Streść", "Summarize"), systemImage: "text.redaction") }
            Button { ai(L("Tłumaczę…", "Translating…"), Self.translate) } label: { Label(L("Przetłumacz PL ↔ EN", "Translate PL ↔ EN"), systemImage: "globe") }
            Button { ai(L("Piszę e-mail…", "Writing an email…"), Self.email) } label: { Label(L("Zrób z tego e-mail", "Turn into an email"), systemImage: "envelope") }
        } label: { Image(systemName: "sparkles") }
        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working != nil || listening)
    }

    private static let rules = " Keep the original language unless asked to translate. Keep every fact, name and number. Reply with the result only, no comments."
    private static let tidy = "Clean up this note: fix grammar, punctuation and paragraphs, remove repetition and filler." + rules
    private static let bullets = "Turn this note into a clear bullet list (use '• '), grouping related points." + rules
    private static let summary = "Summarize this note in a few short sentences." + rules
    private static let translate = "If the text is Polish, translate it to natural English; otherwise translate it to natural Polish. Keep the formatting. Reply with the translation only."
    private static let email = "Rewrite this note as a short, friendly, well-structured email with a greeting and sign-off." + rules

    private func ai(_ label: String, _ prompt: String) {
        focused = false
        working = label
        message = nil
        let before = text
        Task {
            do {
                let token = try await Account.shared.bearer()
                let reply = try await CloudClient(server: Shared.server, code: token).chat(system: prompt, user: before)
                var out = reply
                if let r = out.range(of: "</think>") { out = String(out[r.upperBound...]) }
                out = out.trimmingCharacters(in: .whitespacesAndNewlines)
                if !out.isEmpty && text == before {
                    undoText = before
                    withAnimation { text = out }
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            } catch let e as CloudError where e.kind == .limit {
                show(L("Dzienny limit funkcji AI wykorzystany. Spróbuj jutro.", "Daily AI limit used. Try again tomorrow."))
            } catch let e as CloudError where e.kind == .blocked {
                show(CloudClient.blockedText(until: e.message))
            } catch {
                show(L("Nie udało się. Sprawdź internet i spróbuj ponownie.", "That didn’t work. Check the internet and try again."))
            }
            working = nil
        }
    }

    // MARK: dictation

    private func startListening() {
        guard !listening else { return }
        focused = false
        message = nil
        guard Account.shared.ready else { show(L("Zaloguj się na karcie Konto, by dyktować.", "Sign in on the Account tab to dictate.")); return }
        if !DictationPermission.granted {
            DictationPermission.request { ok in
                if ok { startListening() } else { show(L("Zezwól na mikrofon w Ustawieniach.", "Allow the microphone in Settings.")) }
            }
            return
        }
        guard session.startHere() else { show(session.lastError ?? L("Mikrofon nie działa.", "The microphone isn’t working.")); return }
        level = 0
        listening = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func cancelListening() {
        session.cancelHere()
        listening = false
    }

    private func finishListening() {
        listening = false
        working = L("Piszę…", "Writing…")
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        session.finishHere { result, err in
            working = nil
            if !result.isEmpty {
                let sep = text.isEmpty || text.hasSuffix("\n") ? "" : "\n"
                withAnimation { text += sep + result }
                return
            }
            switch err {
            case "short": show(L("Mów trochę dłużej.", "Speak a little longer."))
            case "silence", "": show(L("Nic nie usłyszałem.", "Didn’t hear anything."))
            case "offline": show(L("Brak połączenia.", "No connection."))
            case "limit": show(L("Limit słów wykorzystany. Szczegóły: Konto → Twój plan.", "Word limit reached. Details: Account → Your plan."))
            case "blocked": show(CloudClient.blockedText())
            case "nocode", "badcode": show(L("Zaloguj się ponownie.", "Sign in again."))
            default: show(L("Głosay Cloud nie odpowiedział.", "Glosay Cloud didn’t respond."))
            }
        }
    }

    private func show(_ text: String) {
        withAnimation { message = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { withAnimation { if message == text { message = nil } } }
    }

    private func save() {
        guard loaded else { return }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        if Store.shared.notes.first(where: { $0.id == noteId })?.text == text { return }
        model.saveNote(Note(id: noteId, text: text))
    }
}

/// The Glosay G on cobalt: the dot inside swells with your voice.
struct ListeningG: View {
    let level: CGFloat
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let ink: Color = scheme == .dark ? .black : .white
        ZStack {
            Circle().fill(Color.glosBlue)
            // From three o'clock round to half past one: the gap makes the ring a G.
            Circle().trim(from: 0, to: 0.875)
                .stroke(ink, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .frame(width: 29, height: 29)
            Circle().fill(ink)
                .frame(width: 9, height: 9)
                .scaleEffect(1 + level * 1.05)
                .animation(.linear(duration: 0.07), value: level)
        }
        .frame(width: 56, height: 56)
    }
}
