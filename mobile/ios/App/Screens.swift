import AVFoundation
import AuthenticationServices
import CryptoKit
import GlosCore
import SwiftUI

// MARK: - Look

extension Color {
    // All colours come from the Glosay design tokens (design/tokens.json → GlosCore/DesignTokens.swift).
    static let glosBlue = Color(DesignTokens.Colors.listen)
    static let glosDeep = Color(DesignTokens.Colors.listenDeep)
    /// Warm off-white page (near-black in dark mode).
    static let paper = Color(DesignTokens.Colors.surface)
    /// Cards on the page.
    static let sheet = Color(DesignTokens.Colors.surfaceRaised)
    /// Glosay cobalt, soft: tiles, avatars and sample boxes.
    static let accentSoft = Color(DesignTokens.Colors.brandSoft)
    /// Glosay cobalt for active days.
    static let accentSoftStrong = Color(DesignTokens.Colors.listen)
    static let success = Color(DesignTokens.Colors.success)
    static let record = Color(DesignTokens.Colors.record)
    static let recordInk = Color(DesignTokens.Colors.recordInk)
    static let ink = Color(DesignTokens.Colors.ink)
    /// Text on cobalt: white in light mode, ink in dark mode.
    static let onAccent = Color(DesignTokens.Colors.onBrand)
    static let warning = Color(DesignTokens.Colors.warning)
}

extension Font {
    /// Serif display type for big headings.
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .regular, design: .serif) }
}

/// Ink capsule button (paper text). `main: true` is the one cobalt button per screen (60/30/10).
struct PillButtonStyle: ButtonStyle {
    var compact = false
    var main = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .subheadline.weight(.semibold) : .headline)
            .foregroundStyle(main ? Color.onAccent : Color.paper)
            .padding(.horizontal, compact ? 14 : 28)
            .frame(height: compact ? 34 : 52)
            .background(main ? Color.glosBlue : Color.ink, in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Round icon button used in screen headers.
struct CircleButton: View {
    let systemName: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .background(Color.sheet, in: Circle())
                .overlay(Circle().stroke(Color.primary.opacity(0.08)))
                .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
    }
}

/// Centered title with optional buttons on the right, like a quiet navigation bar.
struct ScreenHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        ZStack {
            Text(title).font(.system(size: 20, weight: .semibold))
            HStack(spacing: 10) { Spacer(); trailing() }
        }
        .frame(height: 56)
        .padding(.horizontal, 16)
    }
}

// MARK: - Root

enum AppTab: Hashable { case dictation, notes, voice, account }

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var phase
    @State private var tab = AppTab.dictation

    var body: some View {
        ZStack {
            page(.dictation) { HomeView() }
            page(.notes) { ScratchpadView() }
            page(.voice) { MyVoiceView() }
            page(.account) { SettingsView() }
        }
        .safeAreaInset(edge: .bottom) {
            if !model.editingNote { TabPill(tab: $tab).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(.easeInOut(duration: 0.2), value: model.editingNote)
        .background(Color.paper.ignoresSafeArea())
        .onChange(of: phase) { p in
            if p == .active { model.reload(); if model.signedIn { Task { await model.sync() } } }
        }
    }

    /// Keeps every tab alive so switching is instant and scroll positions stay put.
    private func page<V: View>(_ t: AppTab, @ViewBuilder _ content: () -> V) -> some View {
        content()
            .opacity(tab == t ? 1 : 0)
            .allowsHitTesting(tab == t)
            .accessibilityHidden(tab != t)
    }
}

struct TabPill: View {
    @Binding var tab: AppTab
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 4) {
            item(.dictation, "mic", L("Dyktowanie", "Dictate"))
            item(.notes, "note.text", L("Notatki", "Notes"))
            item(.voice, "character.book.closed", L("Słowa", "Words"))
            item(.account, "person.crop.circle", L("Konto", "Account"))
        }
        .padding(6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.08), radius: 18, y: 6)
        .padding(.horizontal, 16)
        .padding(.bottom, 2)
    }

    private func item(_ t: AppTab, _ icon: String, _ title: String) -> some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { tab = t }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium))
                Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(tab == t ? Color.primary : Color.primary.opacity(0.75))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background {
                if tab == t { Capsule().fill(Color.primary.opacity(0.08)).matchedGeometryEffect(id: "tab", in: ns) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Dictation

struct HomeView: View {
    @EnvironmentObject var session: DictationSession
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @State private var searching = false
    @State private var micAllowed = DictationPermission.granted
    @State private var login = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScreenHeader(title: L("Dyktowanie", "Dictate")) {
                    CircleButton(systemName: searching ? "xmark" : "magnifyingglass") {
                        withAnimation(.easeInOut(duration: 0.2)) { searching.toggle(); if !searching { query = "" } }
                    }
                    sessionToggle
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if searching { searchField }
                        sessionCard
                        if model.openedFromKeyboard && session.active { backHint }
                        if !(model.signedIn || !Shared.code.isEmpty) || !micAllowed { setupCard }
                        if !searching { StatsCarousel(stats: StatsCalc.compute(model.history)) }
                        HistoryList(query: query)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Color.paper.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: session.historyVersion) { _ in model.reload() }
            .sheet(isPresented: $login) { LoginSheet() }
        }
    }

    /// Top-right switch: the dictation session on or off.
    private var sessionToggle: some View {
        Toggle("", isOn: Binding(get: { session.active }, set: { $0 ? start() : session.stop() }))
            .labelsHidden()
            .tint(.success)
            .padding(.horizontal, 10)
            .frame(height: 44)
            .background(Color.sheet, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
            .accessibilityLabel(L("Sesja dyktowania", "Dictation session"))
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(L("Szukaj w historii", "Search history"), text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(Color.sheet, in: Capsule())
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    @ViewBuilder private var sessionCard: some View {
        if session.active {
            HStack(spacing: 12) {
                PulseDot()
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Mikrofon gotowy", "Microphone ready")).font(.headline)
                    Text(Shared.sessionMinutes <= 0
                         ? L("Przytrzymaj mikrofon na klawiaturze Głosay w dowolnej aplikacji. Działa, dopóki go nie wyłączysz.",
                             "Hold the mic on the Glosay keyboard in any app. Stays on until you turn it off.")
                         : L("Przytrzymaj mikrofon na klawiaturze Głosay w dowolnej aplikacji. Wyłączy się po \(Shared.sessionMinutes) min bez dyktowania.",
                             "Hold the mic on the Glosay keyboard in any app. Turns off after \(Shared.sessionMinutes) min without dictation."))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if session.busy { ProgressView() }
            }
            .card()
        } else {
            VStack(spacing: 14) {
                Text(L("Włącz mikrofon", "Start a session")).font(.display(32)).multilineTextAlignment(.center)
                Text(L("iPhone nie pozwala klawiaturom używać mikrofonu, więc słucha aplikacja Głosay. Włącz sesję i dyktuj w dowolnej aplikacji.",
                       "iPhone doesn’t let keyboards use the microphone, so the Glosay app listens. Start a session, then dictate in any app."))
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let err = session.lastError { Text(err).font(.subheadline).foregroundStyle(Color.recordInk).multilineTextAlignment(.center) }
                Button(L("Włącz", "Start"), action: start).buttonStyle(PillButtonStyle(main: true))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28).padding(.horizontal, 22)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
        }
    }

    private var backHint: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.uturn.left.circle.fill").font(.title2).foregroundStyle(.primary)
            Text(L("Gotowe. Wróć do poprzedniej aplikacji: stuknij „◀” w lewym górnym rogu.", "Ready. Go back to your previous app: tap “◀” in the top-left corner."))
                .font(.subheadline.weight(.semibold))
        }
        .card()
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Dokończ konfigurację", "Finish setup")).font(.display(24))
            SetupRow(n: 1, title: L("Dodaj klawiaturę i pełny dostęp", "Add the keyboard and Full Access"),
                     sub: L("Ustawienia → Głosay → Klawiatury", "Settings → Glosay → Keyboards"), done: false, action: L("Otwórz", "Open")) {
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

    private func start() {
        if DictationPermission.granted { session.start() } else {
            DictationPermission.request { ok in micAllowed = ok; if ok { session.start() } }
        }
    }
}

struct PulseDot: View {
    @State private var on = false
    var body: some View {
        ZStack {
            Circle().fill(Color.success.opacity(0.25)).frame(width: 26, height: 26).scaleEffect(on ? 1 : 0.5).opacity(on ? 0 : 1)
            Circle().fill(Color.success).frame(width: 10, height: 10)
        }
        .frame(width: 26, height: 26)
        .onAppear { withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { on = true } }
    }
}

struct SetupRow: View {
    let n: Int, title: String, sub: String, done: Bool, action: String
    let tap: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(done ? Color.success : Color.primary).frame(width: 28, height: 28)
                if done { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) }
                else { Text("\(n)").font(.subheadline.bold()).foregroundStyle(Color(.systemBackground)) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(sub).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !done { Button(action, action: tap).buttonStyle(PillButtonStyle(compact: true)) }
        }
    }
}

// MARK: Stats

struct StatsCarousel: View {
    let stats: Stats
    @State private var page = 0

    var body: some View {
        VStack(spacing: 12) {
            TabView(selection: $page) {
                streak.tag(0)
                week.tag(1)
                speed.tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 238)
            HStack(spacing: 7) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(Color.primary.opacity(i == page ? 0.85 : 0.2)).frame(width: 7, height: 7)
                }
            }
        }
    }

    private func panel<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        VStack(spacing: 14) { content() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 18)
            .background(Color.sheet, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous).stroke(Color.primary.opacity(0.06)))
            .padding(.horizontal, 2)
    }

    /// Seven days at a glance: a filled square for each day you dictated.
    private var streak: some View {
        panel {
            Text(L("Twój tydzień", "Your week")).font(.display(32))
            Text(stats.streak > 0
                 ? L("Dyktujesz \(stats.streak) \(stats.streak == 1 ? "dzień" : "dni") z rzędu", "Dictating \(stats.streak) day\(stats.streak == 1 ? "" : "s") in a row")
                 : L("Podyktuj coś dziś", "Dictate something today"))
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(0..<7, id: \.self) { i in
                    let done = stats.days[i] > 0
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                            .fill(done ? Color.accentSoftStrong : Color.primary.opacity(0.06))
                            .frame(height: 34)
                            .overlay {
                                if i == 6 { RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous).stroke(Color.primary.opacity(0.5), lineWidth: 1.5) }
                            }
                        Text(dayLabel(6 - i)).font(.caption2.weight(.medium)).foregroundStyle(done ? .primary : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 4)
        }
    }

    private var week: some View {
        let maxDay = max(stats.days.max() ?? 0, 1)
        return panel {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(stats.weekWords)").font(.display(46)).contentTransition(.numericText())
                Text(L("słów w tym tygodniu", "words this week")).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(0..<7, id: \.self) { i in
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                            .fill(i == 6 ? Color.primary : Color.primary.opacity(0.18))
                            .frame(height: max(6, 80 * CGFloat(stats.days[i]) / CGFloat(maxDay)))
                        Text(dayLabel(6 - i)).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 104, alignment: .bottom)
        }
    }

    private var speed: some View {
        panel {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(stats.wpm > 0 ? "\(stats.wpm)" : "–").font(.display(46))
                Text(L("słów na minutę", "words per minute")).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                mini("\(stats.savedMinutes) min", L("zaoszczędzone", "saved"), "clock")
                mini("\(Shared.wordsTotal)", L("słów łącznie", "words total"), "text.word.spacing")
            }
        }
    }

    private func mini(_ value: String, _ label: String, _ icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(value).font(.headline)
                Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
    }

    /// Short weekday name, `ago` days before today.
    private func dayLabel(_ ago: Int) -> String {
        let d = Calendar.current.date(byAdding: .day, value: -ago, to: Date()) ?? Date()
        if ago == 0 { return L("Dziś", "Today") }
        return d.formatted(.dateTime.weekday(.abbreviated))
    }
}

// MARK: History

struct HistoryList: View {
    @EnvironmentObject var model: AppModel
    let query: String

    var body: some View {
        let items = model.history.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }
        let cal = Calendar.current
        let groups = Dictionary(grouping: items) { cal.startOfDay(for: Date(timeIntervalSince1970: $0.ts)) }
            .sorted { $0.key > $1.key }
        VStack(alignment: .leading, spacing: 18) {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Text(query.isEmpty ? L("Jeszcze nic", "No dictations yet") : L("Brak wyników", "No results")).font(.display(28))
                    Text(L("Tu pojawi się wszystko, co podyktujesz. Historia zostaje tylko na tym telefonie.",
                           "Everything you dictate shows up here. History stays on this phone only."))
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            }
            ForEach(groups, id: \.key) { group in
                VStack(alignment: .leading, spacing: 10) {
                    Text(title(group.key)).font(.title3.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 6)
                    VStack(spacing: 0) {
                        ForEach(Array(group.value.sorted { $0.ts > $1.ts }.enumerated()), id: \.element.id) { i, h in
                            if i > 0 { Divider().padding(.horizontal, 22) }
                            HistoryRow(item: h)
                        }
                    }
                    .background(Color.sheet, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
                }
            }
        }
        .padding(.top, 4)
    }

    private func title(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return L("Dziś", "Today") }
        if cal.isDateInYesterday(day) { return L("Wczoraj", "Yesterday") }
        return day.formatted(.dateTime.day().month(.abbreviated))
    }
}

struct HistoryRow: View {
    @EnvironmentObject var model: AppModel
    let item: HistoryItem
    @State private var open = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.text)
                .font(.body)
                .lineLimit(open ? nil : 3)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Text(Date(timeIntervalSince1970: item.ts), format: .dateTime.hour().minute())
                Text("·")
                Text("\(item.words) " + L("sł.", "words"))
                Spacer()
            }
            .font(.subheadline).foregroundStyle(.secondary)
            if open {
                HStack(spacing: 8) {
                    Button {
                        UIPasteboard.general.string = item.text
                        copied = true
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } label: { Label(copied ? L("Skopiowano", "Copied") : L("Kopiuj", "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc") }
                        .buttonStyle(PillButtonStyle(compact: true))
                    // Shows "Added" once this text is in Notes, and never saves it twice.
                    let added = model.notes.contains { $0.text == item.text }
                    Button {
                        guard !added else { return }
                        model.saveNote(Note(text: item.text))
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } label: {
                        Label(added ? L("Dodano", "Added") : L("Do notatki", "To note"), systemImage: added ? "checkmark" : "note.text.badge.plus")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).frame(height: 34)
                            .background(Color.primary.opacity(added ? 0.04 : 0.07), in: Capsule())
                            .foregroundStyle(added ? Color.secondary : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .disabled(added)
                    .animation(.easeOut(duration: 0.15), value: added)
                    Button(role: .destructive) { Store.shared.deleteHistory(item.ts); model.reload() } label: {
                        Label(L("Usuń", "Delete"), systemImage: "trash").font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).frame(height: 34)
                            .background(Color.record.opacity(0.1), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.recordInk)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } }
    }
}

// MARK: - My Voice

struct MyVoiceView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScreenHeader(title: L("Słowa i styl", "Words & style")) { EmptyView() }
                ScrollView {
                    VStack(spacing: 12) {
                        link(.word, "character.book.closed.fill", L("Słownik", "Dictionary"),
                             count(.word, L("słów", "words")), L("Imiona i nazwy, które Głosay ma pisać poprawnie", "Names and terms Glosay should spell right"))
                        link(.replace, "arrow.left.arrow.right", L("Zamiany", "Replacements"),
                             count(.replace, L("zamian", "replacements")), L("Gdy usłyszy jedno, wpisze drugie", "When it hears one thing, it writes another"))
                        link(.snippet, "scissors", L("Fragmenty", "Snippets"),
                             count(.snippet, L("fragmentów", "snippets")), L("Krótka fraza wstawia dłuższy tekst", "A short phrase inserts a longer text"))
                        NavigationLink { StylesView() } label: {
                            VoiceCard(icon: "text.bubble.fill", title: L("Styl", "Style"), detail: toneName(Shared.tone("chat")),
                                      sub: L("Luźno czy oficjalnie, osobno dla czatu i maila", "Casual or formal, per kind of app"))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Color.paper.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func count(_ k: Entry.Kind, _ noun: String) -> String {
        "\(model.entries.filter { $0.kind == k }.count) \(noun)"
    }

    private func link(_ k: Entry.Kind, _ icon: String, _ title: String, _ detail: String, _ sub: String) -> some View {
        NavigationLink { EntriesView(kind: k, title: title) } label: {
            VoiceCard(icon: icon, title: title, detail: detail, sub: sub)
        }
        .buttonStyle(.plain)
    }

    private func toneName(_ t: String) -> String {
        switch t {
        case "formal": return L("Formalnie", "Formal")
        case "very_casual": return L("Luźno", "Very casual")
        default: return L("Swobodnie", "Casual")
        }
    }
}

struct VoiceCard: View {
    let icon: String, title: String, detail: String, sub: String
    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Color.primary)
                .frame(width: 76, height: 76)
                .background(Color.accentSoft, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title3.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                Text(sub).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(18)
        .background(Color.sheet, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
    }
}

struct EntriesView: View {
    @EnvironmentObject var model: AppModel
    let kind: Entry.Kind
    let title: String
    @State private var adding = false
    @State private var a = ""
    @State private var b = ""

    var body: some View {
        List {
            Section {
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
                    .listRowBackground(Color.sheet)
                }
                .onDelete { idx in idx.map { list[$0] }.forEach(model.remove) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.paper.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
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

    private var hint: String {
        switch kind {
        case .word: return L("Imiona, nazwy i terminy. Głosay zapisze je poprawnie i odmieni: Kowalczyk → Kowalczyka.", "Names, brands and terms. Glosay spells them right in every form.")
        case .replace: return L("Gdy Głosay usłyszy pierwsze, wpisze drugie. Np. „glosay” → „Głosay”.", "When Glosay hears the first, it writes the second.")
        case .snippet: return L("Powiedz krótką frazę, a Głosay wstawi cały tekst. Np. „mój adres”.", "Say a short phrase and Glosay inserts the full text.")
        }
    }
}

// MARK: - Styles

struct StylesView: View {
    @EnvironmentObject var model: AppModel
    @State private var rewrite = Shared.rewrite

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: $rewrite) {
                    VStack(alignment: .leading) {
                        Text(L("Dopasuj styl", "Match the style")).font(.headline)
                        Text(L("Wyłączone: tylko interpunkcja i usuwanie „yyy”.", "Off: punctuation and filler removal only.")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tint(.success)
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
        .background(Color.paper.ignoresSafeArea())
        .navigationTitle(L("Styl", "Style"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

struct ToneCard: View {
    @EnvironmentObject var model: AppModel
    let key: String, title: String, apps: String
    @State private var tone = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.display(24))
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
                .background(Color.accentSoft.opacity(0.6), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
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

// MARK: - Account

extension View {
    /// Keeps the last rows of a form clear of the floating tab bar. The bar's own inset (RootView)
    /// doesn't reach a form inside a NavigationStack.
    func roomForTabBar() -> some View {
        safeAreaInset(edge: .bottom) { Color.clear.frame(height: 84) }
    }
}

/// Access code and server address. On its own page, with the fields at the top, so the keyboard never covers them.
/// An empty address means the normal Glosay server.
struct ServerView: View {
    @State private var code = Shared.code
    @State private var server = Shared.server

    var body: some View {
        Form {
            Section(L("Serwer", "Server")) {
                TextField(CloudClient.defaultServer, text: $server)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .modifier(ClearButton(text: $server))
                    .onChange(of: server) { Shared.server = $0 }
            }
            .listRowBackground(Color.sheet)
            Section(L("Kod dostępu (opcjonalnie)", "Access code (optional)")) {
                TextField(L("Kod dostępu (opcjonalnie)", "Access code (optional)"), text: $code)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: code) { Shared.code = $0 }
            }
            .listRowBackground(Color.sheet)
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.paper.ignoresSafeArea())
        .navigationTitle(L("Kod bety i serwer", "Beta code and server"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A small x that empties the field in one tap.
private struct ClearButton: ViewModifier {
    @Binding var text: String
    func body(content: Content) -> some View {
        HStack {
            content
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("Wyczyść", "Clear"))
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openURL) private var openURL
    @State private var login = false
    @State private var language = Shared.language
    @State private var spoken = Shared.spokenLanguages
    @State private var saveHistory = Shared.saveHistory
    @State private var speechHints = Shared.speechHints
    @State private var sessionMinutes = Shared.sessionMinutes
    @State private var confirmClear = false
    @State private var admin = Account.shared.isAdmin
    @State private var showDetails = false
    @State private var showPlan = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScreenHeader(title: L("Konto", "Account")) { if model.signedIn { accountMenu } }
                Form {
                    Section { profile }.listRowBackground(Color.sheet)
                    Section(L("Konto", "Account")) {
                        if model.signedIn {
                            NavigationLink(L("Twoje dane", "Your details")) { DetailsView() }
                            NavigationLink(L("Twój plan i limit słów", "Your plan and word limit")) { PlusView() }
                        } else {
                            Button(L("Zaloguj się lub utwórz konto", "Sign in or create an account")) { login = true }
                        }
                    }
                    .listRowBackground(Color.sheet)
                    .task(id: model.signedIn) {
                        admin = Account.shared.isAdmin
                        guard model.signedIn else { return }
                        _ = try? await Account.shared.planInfo()
                        admin = Account.shared.isAdmin
                        if (try? await Account.shared.profile()) != nil { model.name = Account.shared.name }
                    }
                    Section {
                        ForEach(Languages.available, id: \.self) { code in
                            Toggle(Languages.name(code), isOn: Binding(
                                get: { spoken.contains(code) },
                                set: { on in
                                    var next = spoken.filter { $0 != code }
                                    if on { next.append(code) }
                                    guard !next.isEmpty else { return } // at least one language
                                    spoken = Languages.available.filter { next.contains($0) }
                                    Shared.spokenLanguages = spoken
                                    if !spoken.contains(language) { Shared.language = "auto"; language = "auto" }
                                    model.pushSettings()
                                }))
                        }
                        Picker(L("Rozpoznawanie", "Recognition"), selection: $language) {
                            Text(L("Automatycznie", "Automatic")).tag("auto")
                            ForEach(spoken, id: \.self) { Text(Languages.name($0)).tag($0) }
                        }
                        .onChange(of: language) { v in if v != Shared.language { Shared.language = v; model.pushSettings() } }
                        // Changed on the website or another phone: show what the sync brought.
                        .onChange(of: model.syncing) { busy in if !busy { spoken = Shared.spokenLanguages; language = Shared.language } }
                    } header: { Text(L("Języki, którymi mówisz", "Languages you speak")) } footer: {
                        Text(L("Głosay sam rozpoznaje, w którym języku mówisz, i uczy się, którego używasz najczęściej. Nie musisz niczego przełączać.",
                               "Glosay detects which language you speak and learns which one you use most. You don't need to switch anything."))
                    }
                    .listRowBackground(Color.sheet)
                    Section {
                        Picker(L("Mikrofon gotowy przez", "Keep the mic ready for"), selection: $sessionMinutes) {
                            Text("15 min").tag(15)
                            Text(L("1 godz.", "1 hour")).tag(60)
                            Text(L("4 godz.", "4 hours")).tag(240)
                            Text(L("8 godz.", "8 hours")).tag(480)
                            Text(L("Do wyłączenia", "Until I turn it off")).tag(0)
                        }
                        .onChange(of: sessionMinutes) { Shared.sessionMinutes = $0 }
                    } header: { Text(L("Sesja dyktowania", "Dictation session")) } footer: {
                        Text(L("Po tym czasie bez dyktowania mikrofon wyłącza się sam, żeby oszczędzać baterię. „Do wyłączenia” = otwierasz aplikację tylko po restarcie telefonu; wyłączysz ją z ekranu blokady. Po rozmowie lub Siri Głosay wraca sam.",
                               "After this long without dictating, the mic turns off to save battery. \"Until I turn it off\" means you only open the app after restarting the phone; turn it off from the Lock Screen. Glosay comes back by itself after calls or Siri."))
                    }
                    .listRowBackground(Color.sheet)
                    Section {
                        Toggle(L("Podpowiadaj słownik rozpoznawaniu mowy", "Use the dictionary as speech hints"), isOn: $speechHints)
                            .tint(.success)
                            .onChange(of: speechHints) { Shared.speechHints = $0 }
                    } footer: {
                        Text(L("Włączone: rozpoznawanie mowy dostaje Twoje słowa ze słownika jako podpowiedzi. Jeśli Głosay często źle słyszy zwykłe słowa, wyłącz i porównaj. Słownik i tak poprawia pisownię przy porządkowaniu tekstu.",
                               "On: speech recognition gets your dictionary words as hints. If Glosay often mishears ordinary words, turn this off and compare. The dictionary still fixes spelling during clean-up."))
                    }
                    .listRowBackground(Color.sheet)
                    Section {
                        Toggle(L("Zapisuj historię na telefonie", "Keep history on this phone"), isOn: $saveHistory)
                            .tint(.success)
                            .onChange(of: saveHistory) { Shared.saveHistory = $0 }
                        Button(L("Wyczyść historię", "Clear history"), role: .destructive) { confirmClear = true }
                    } header: { Text(L("Prywatność", "Privacy")) } footer: {
                        Text(L("Twój głos przetwarza Głosay Cloud na serwerach w UE (Mistral). Głosay nigdy nie zapisuje nagrań; Mistral może je przechowywać i używać ich do ulepszania swoich modeli. Notatki synchronizują się z kontem, gdy jesteś zalogowany.",
                               "Your voice is processed by Glosay Cloud on EU servers (Mistral). Glosay never stores recordings; Mistral may keep them and use them to improve its models. Notes sync to your account when you are signed in."))
                    }
                    .listRowBackground(Color.sheet)
                    Section {
                        NavigationLink(L("Kod bety i serwer", "Beta code and server")) { ServerView() }
                    }
                    .listRowBackground(Color.sheet)
                }
                .scrollContentBackground(.hidden)
                .roomForTabBar()
            }
            .background(Color.paper.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showDetails) { DetailsView() }
            .navigationDestination(isPresented: $showPlan) { PlusView() }
            .sheet(isPresented: $login) { LoginSheet() }
            .confirmationDialog(L("Wyczyścić historię?", "Clear history?"), isPresented: $confirmClear, titleVisibility: .visible) {
                Button(L("Wyczyść", "Clear"), role: .destructive) { Store.shared.clearHistory(); model.reload() }
            }
        }
    }

    /// Everything about the account in one place. "Admin mode" shows only for owners and admins.
    private var accountMenu: some View {
        Menu {
            Section(model.email) {
                Button { showDetails = true } label: { Label(L("Twoje dane", "Your details"), systemImage: "person") }
                Button { showPlan = true } label: { Label(L("Twój plan i limit słów", "Your plan and word limit"), systemImage: "star") }
                Button { Task { await model.sync() } } label: { Label(L("Synchronizuj teraz", "Sync now"), systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(model.syncing)
            }
            Section {
                Button { open(Account.shared.accountPageURL(part: "contact")) } label: { Label(L("Kontakt", "Contact us"), systemImage: "envelope") }
                Button { open(Account.shared.accountPageURL(part: "account")) } label: { Label(L("Pobierz moje dane", "Download my data"), systemImage: "square.and.arrow.down") }
                Button { open(Account.shared.accountPageURL) } label: { Label(L("Zarządzaj kontem w przeglądarce", "Manage account online"), systemImage: "safari") }
            }
            if admin {
                Section {
                    Button { open(Account.shared.adminPageURL) } label: { Label(L("Tryb administratora", "Admin mode"), systemImage: "shield") }
                }
            }
            Section {
                Button { model.signOut() } label: { Label(L("Wyloguj", "Sign out"), systemImage: "rectangle.portrait.and.arrow.right") }
                Button(role: .destructive) { open(Account.shared.deleteAccountURL) } label: { Label(L("Usuń konto", "Delete account"), systemImage: "trash") }
            }
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.primary)
                .frame(width: 44, height: 44)
                .background(Color.sheet, in: Circle())
                .overlay(Circle().stroke(Color.primary.opacity(0.08)))
        }
        .accessibilityLabel(L("Menu", "Menu"))
    }

    private func open(_ url: URL?) { if let url { openURL(url) } }

    private var profile: some View {
        let stats = StatsCalc.compute(model.history)
        let name = model.signedIn ? (model.name.isEmpty ? model.email : model.name) : L("Nie zalogowano", "Not signed in")
        return VStack(spacing: 10) {
            Text(String(name.first.map { String($0).uppercased() } ?? "G"))
                .font(.display(38))
                .frame(width: 88, height: 88)
                .background(Color.accentSoft, in: Circle())
            Text(name).font(.headline).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 14) {
                Label("\(Shared.wordsTotal) " + L("słów", "words"), systemImage: "text.word.spacing")
                Label(stats.wpm > 0 ? "\(stats.wpm) " + L("sł./min", "WPM") : "– " + L("sł./min", "WPM"), systemImage: "trophy")
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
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
                        Text(L("Kliknij link w e-mailu (na dowolnym urządzeniu). Głosay zaloguje Cię sam.", "Tap the link in the email (on any device). Glosay signs you in by itself."))
                            .font(.footnote).foregroundStyle(.secondary)
                            .task {
                                // Signs in by itself as soon as the link is tapped.
                                while !Task.isCancelled {
                                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                                    if (try? await Account.shared.verifyCode(email: email.trimmed)) != nil { await model.sync(); dismiss(); break }
                                }
                            }
                    }
                    if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(good ? Color.success : Color.recordInk) }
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
            .padding(20)
            .background(Color.sheet, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
    }
}

extension View {
    func card() -> some View { modifier(CardStyle()) }
}
