import SwiftUI
import GlosCore
import RevenueCat

/// Plan, words used, and buying Plus in the App Store (through RevenueCat, so Plus also unlocks
/// Android, Mac and Windows on the same account). Buying shows only when paid plans are switched on.
@MainActor
final class PlusModel: ObservableObject {
    @Published var info: PlanInfo?
    @Published var packages: [Package] = []
    @Published var busy = false
    @Published var message: String?
    @Published var loading = true

    func load() async {
        loading = true
        defer { loading = false }
        info = try? await Account.shared.planInfo()
        guard let info, info.billing, let uid = info.accountId,
              let key = await Account.shared.storeKey() else { return }
        if !Purchases.isConfigured {
            Purchases.configure(with: Configuration.Builder(withAPIKey: key).with(appUserID: uid).build())
        } else if Purchases.shared.appUserID != uid {
            _ = try? await Purchases.shared.logIn(uid)
        }
        if let current = try? await Purchases.shared.offerings().current {
            // Yearly first: it is the better deal.
            packages = current.availablePackages.sorted { ($0.packageType == .annual ? 0 : 1) < ($1.packageType == .annual ? 0 : 1) }
        }
    }

    func buy(_ p: Package) async {
        busy = true
        defer { busy = false }
        do {
            let result = try await Purchases.shared.purchase(package: p)
            if result.userCancelled { return }
            message = L("Dziękujemy! Plus jest aktywny na wszystkich Twoich urządzeniach.", "Thank you! Plus is active on all your devices.")
            await waitForPlus()
        } catch {
            message = L("Zakup się nie udał. Nic nie zostało pobrane.", "The purchase didn't go through. You weren't charged.")
        }
    }

    func restore() async {
        busy = true
        defer { busy = false }
        do {
            let info = try await Purchases.shared.restorePurchases()
            if info.entitlements["plus"]?.isActive == true {
                message = L("Przywrócono Plus.", "Plus restored.")
                await waitForPlus()
            } else {
                message = L("Nie znaleziono zakupów na tym koncie Apple.", "No purchases found for this Apple account.")
            }
        } catch {
            message = L("Nie udało się przywrócić zakupów.", "Couldn't restore purchases.")
        }
    }

    /// The store tells our server within seconds; check a few times so the screen shows Plus.
    private func waitForPlus() async {
        for _ in 0..<6 {
            if let i = try? await Account.shared.planInfo() {
                info = i
                if i.isPaid { return }
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }
}

enum PlanText {
    static func name(_ plan: String) -> String {
        switch plan {
        case "plus": return "Plus"
        case "team": return L("Zespoły", "Teams")
        case "trial": return L("Próba", "Trial")
        case "beta": return L("Beta", "Beta")
        case "code": return L("Kod bety", "Beta code")
        default: return L("Darmowy", "Free")
        }
    }

    static func date(_ d: Date?) -> String {
        guard let d else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: uiLanguage == "en" ? "en_GB" : uiLanguage)
        f.setLocalizedDateFormatFromTemplate("d MMMM")
        return f.string(from: d)
    }

    static func usage(_ i: PlanInfo) -> String {
        guard let limit = i.limit else { return L("Za darmo i bez limitu w czasie bety", "Free and unlimited during the beta") }
        let n = i.words.formatted(), l = limit.formatted()
        var s: String
        switch i.period {
        case "month": s = L("\(n) z \(l) słów z pełną szybkością w tym miesiącu", "\(n) of \(l) words at full speed this month")
        case "trial": s = L("\(n) z \(l) słów próby · do \(date(i.resets))", "\(n) of \(l) trial words · until \(date(i.resets))")
        default: s = L("\(n) z \(l) słów w tym tygodniu", "\(n) of \(l) words this week")
        }
        switch i.phase {
        case "slow": s += L(". Dyktowanie działa wolniej do \(date(i.resets)).", ". Dictation is slower until \(date(i.resets)).")
        case "paused": s += L(". Limit wykorzystany, dyktowanie wróci \(date(i.resets)).", ". Limit reached; dictation resumes \(date(i.resets)).")
        default: if i.warn { s = L("Wykorzystano 80%: ", "80% used: ") + s }
        }
        return s
    }
}

struct PlusView: View {
    @StateObject private var m = PlusModel()
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                if let i = m.info {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(PlanText.name(i.plan)).font(.display(30))
                        if let limit = i.limit, limit > 0 {
                            ProgressView(value: min(1, Double(i.words) / Double(limit))).tint(i.phase == "full" ? .primary : Color.warning)
                        }
                        Text(PlanText.usage(i)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                } else if m.loading {
                    ProgressView()
                } else {
                    Text(L("Nie udało się pobrać planu. Sprawdź internet.", "Couldn't load your plan. Check your connection.")).foregroundStyle(.secondary)
                }
            }
            .listRowBackground(Color.sheet)

            if let i = m.info, i.billing, !i.isPaid, !m.packages.isEmpty {
                Section {
                    ForEach(m.packages, id: \.identifier) { p in
                        Button { Task { await m.buy(p) } } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.packageType == .annual ? L("Plus na rok", "Plus yearly") : L("Plus na miesiąc", "Plus monthly")).font(.headline)
                                    if p.packageType == .annual { Text(L("20% taniej", "Save 20%")).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                // The one cobalt button on this screen: the yearly plan.
                                Text(p.storeProduct.localizedPriceString).font(.headline)
                                    .foregroundStyle(p.packageType == .annual ? Color.onAccent : Color.primary)
                                    .padding(.horizontal, p.packageType == .annual ? 14 : 0).padding(.vertical, p.packageType == .annual ? 6 : 0)
                                    .background(p.packageType == .annual ? Color.glosBlue : Color.clear, in: Capsule())
                            }
                        }
                        .disabled(m.busy)
                    }
                } header: { Text(L("Przejdź na Plus", "Get Plus")) } footer: {
                    Text(L("Dyktowanie bez limitu* na iPhonie, Androidzie, Macu i Windows. Subskrypcja odnawia się sama; anulujesz ją w ustawieniach Apple, najpóźniej dzień przed końcem okresu.\n* Po 100 000 słów w miesiącu dyktowanie działa wolniej, po 170 000 wraca od 1. dnia następnego miesiąca.",
                           "Unlimited dictation* on iPhone, Android, Mac and Windows. The subscription renews automatically; cancel it in your Apple settings at least a day before the period ends.\n* After 100,000 words in a month dictation is slower; after 170,000 it resumes on the 1st of the next month."))
                }
                .listRowBackground(Color.sheet)
            }

            if let i = m.info, i.billing {
                Section {
                    if i.isPaid, let u = URL(string: "https://apps.apple.com/account/subscriptions") {
                        Button(L("Zarządzaj subskrypcją", "Manage subscription")) { openURL(u) }
                    }
                    if Purchases.isConfigured {
                        Button(L("Przywróć zakupy", "Restore purchases")) { Task { await m.restore() } }.disabled(m.busy)
                    }
                    if let t = Account.shared.termsURL { Button(L("Regulamin", "Terms of use")) { openURL(t) } }
                    if let p = Account.shared.privacyURL { Button(L("Polityka prywatności", "Privacy policy")) { openURL(p) } }
                }
                .listRowBackground(Color.sheet)
            }

            if let msg = m.message {
                Section { Text(msg) }.listRowBackground(Color.sheet)
            }
        }
        .scrollContentBackground(.hidden)
        .roomForTabBar()
        .background(Color.paper.ignoresSafeArea())
        .navigationTitle(L("Twój plan", "Your plan"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await m.load() }
        .refreshable { await m.load() }
    }
}
