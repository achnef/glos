import AVFoundation
import GlosCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Transcribe with Glosay" in the share sheet: a voice message (WhatsApp, Telegram, Signal), a Voice Memos
/// recording, an audio file or a video (its sound) becomes text, with a readable clean-up, translation, Copy and Save to Notes.
/// The account token comes from the App Group, like the keyboard. Nothing is kept on the server.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        model.close = { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        Task { await model.start(items.flatMap { $0.attachments ?? [] }) }
    }
}

@MainActor
final class ShareModel: ObservableObject {
    enum Phase: Equatable { case loading, done, failed(String) }

    @Published var phase: Phase = .loading
    @Published var result: CloudClient.SharedTranscript?
    @Published var showOriginal = false
    @Published var translation: String?
    @Published var translatedTo: String?
    @Published var translating = false
    @Published var flash: String?
    var close: () -> Void = {}

    /// What the person sees and copies: the translation, else the clean-up, else the plain transcript.
    var shown: String {
        if let translation, !showOriginal { return translation }
        guard let r = result else { return "" }
        return showOriginal ? r.text : r.best
    }

    /// Languages to translate into: the app's language first, then the person's other languages.
    var targets: [String] {
        var seen = Set<String>()
        return ([uiLanguage] + Shared.spokenLanguages).filter { $0 != result?.language && seen.insert($0).inserted }
    }

    // Mistral reads these as they are; anything else (Voice Memos .qta, video) is converted to .m4a first.
    private static let direct: Set<String> = ["ogg", "oga", "opus", "mp3", "wav", "m4a", "flac", "webm"]
    private static let maxBytes = 4_000_000

    func start(_ attachments: [NSItemProvider]) async {
        guard Account.shared.ready else {
            phase = .failed(L("Najpierw zaloguj się w aplikacji Głosay.", "Sign in to the Glosay app first."))
            return
        }
        // A link (no recording attached): Dropbox, Google Drive, a podcast .mp3… The server lets Mistral download it.
        let hasMedia = attachments.contains { p in [UTType.audio, .audiovisualContent].contains { p.hasItemConformingToTypeIdentifier($0.identifier) } }
        if !hasMedia, let link = await Self.sharedLink(attachments) {
            await transcribe(link: link)
            return
        }
        guard let provider = attachments.first(where: { p in [UTType.audio, .audiovisualContent, .fileURL, .data].contains { p.hasItemConformingToTypeIdentifier($0.identifier) } }) else {
            phase = .failed(L("Tu nie ma nagrania do przepisania.", "There’s no recording here to transcribe."))
            return
        }
        do {
            var (url, cleanup) = try await Self.copy(provider)
            defer { if cleanup { try? FileManager.default.removeItem(at: url) } }
            if !Self.direct.contains(url.pathExtension.lowercased()) {
                let m4a = try await Self.toM4A(url)
                if cleanup { try? FileManager.default.removeItem(at: url) }
                url = m4a; cleanup = true
            }
            // Videos (round video messages, screen recordings) were turned into their sound above.
            let data = try Data(contentsOf: url)
            guard data.count <= Self.maxBytes else {
                phase = .failed(L("To nagranie jest za długie (do około 30 minut wiadomości głosowej).", "This recording is too long (up to about 30 minutes of voice message)."))
                return
            }
            let token = try await Account.shared.bearer()
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            let r = try await CloudClient(server: Shared.server, code: token)
                .transcribeShared(audio: data, fileName: url.lastPathComponent, mimeType: mime, vocab: Store.shared.personal.vocab)
            guard !r.text.isEmpty else {
                phase = .failed(L("Nie usłyszałem tu żadnych słów.", "I couldn’t hear any words in this."))
                return
            }
            result = r
            phase = .done
        } catch let e as CloudError {
            phase = .failed(Self.message(e))
        } catch {
            phase = .failed(L("Nie udało się otworzyć tego nagrania.", "Couldn’t open this recording."))
        }
    }

    private func transcribe(link: String) async {
        do {
            let token = try await Account.shared.bearer()
            let r = try await CloudClient(server: Shared.server, code: token).transcribeSharedLink(link, vocab: Store.shared.personal.vocab)
            guard !r.text.isEmpty else {
                phase = .failed(L("Nie usłyszałem tu żadnych słów.", "I couldn’t hear any words in this."))
                return
            }
            result = r
            phase = .done
        } catch let e as CloudError {
            if e.kind == .server, e.message.hasSuffix("422") {
                phase = .failed(L("Linków z YouTube, TikToka, Instagrama i podobnych serwisów nie da się przepisać. Udostępnij link do pliku audio lub wideo.",
                                  "Links from YouTube, TikTok, Instagram and similar sites can’t be transcribed. Share a link to an audio or video file."))
            } else if e.kind == .server, e.message.hasSuffix("415") || e.message.hasSuffix("400") {
                phase = .failed(L("Nie udało się pobrać nagrania z tego linku. Musi to być publiczny link do pliku audio lub wideo.",
                                  "Couldn’t get a recording from this link. It must be a public link to an audio or video file."))
            } else {
                phase = .failed(Self.message(e))
            }
        } catch {
            phase = .failed(Self.message(CloudError(.network, error.localizedDescription)))
        }
    }

    /// The first web link among the shared items (a URL, or text that contains one).
    private static func sharedLink(_ attachments: [NSItemProvider]) async -> String? {
        for p in attachments {
            for type in [UTType.url, .plainText] where p.hasItemConformingToTypeIdentifier(type.identifier) {
                let item: NSSecureCoding? = try? await withCheckedThrowingContinuation { cont in
                    p.loadItem(forTypeIdentifier: type.identifier) { item, error in
                        if let error { cont.resume(throwing: error) } else { cont.resume(returning: item) }
                    }
                }
                let text: String?
                switch item {
                case let u as URL: text = u.isFileURL ? nil : u.absoluteString
                case let s as String: text = s
                case let d as Data: text = String(data: d, encoding: .utf8)
                default: text = nil
                }
                if let text, let range = text.range(of: #"https?://[^\s<>"']+"#, options: .regularExpression) {
                    return String(text[range])
                }
            }
        }
        return nil
    }

    func translate(to lang: String) {
        guard let r = result, !translating else { return }
        translating = true
        Task {
            do {
                let token = try await Account.shared.bearer()
                translation = try await CloudClient(server: Shared.server, code: token).translateShared(r.best, to: lang)
                translatedTo = lang
                showOriginal = false
            } catch let e as CloudError {
                show(Self.message(e))
            } catch {
                show(L("Nie udało się przetłumaczyć.", "Couldn’t translate."))
            }
            translating = false
        }
    }

    func copy() {
        UIPasteboard.general.string = shown
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        show(L("Skopiowano", "Copied"))
    }

    func saveNote() {
        Store.shared.saveNote(Note(text: shown))
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        show(L("Zapisano w Notatkach", "Saved to Notes"))
        // Signed in: the note reaches the other devices now; otherwise the app syncs it when it next opens.
        Task.detached { try? await Account.shared.syncNotes() }
    }

    private func show(_ text: String) {
        flash = text
        Task { try? await Task.sleep(nanoseconds: 1_800_000_000); if flash == text { flash = nil } }
    }

    static func message(_ e: CloudError) -> String {
        switch e.kind {
        case .noCode, .badCode: return L("Najpierw zaloguj się w aplikacji Głosay.", "Sign in to the Glosay app first.")
        case .tooLong: return L("To nagranie jest za długie.", "This recording is too long.")
        case .limit:
            if let s = CloudClient.shortfall(message: e.message) {
                return L("To nagranie ma około \(s.estimate) słów, a zostało Ci \(s.left).", "This recording is about \(s.estimate) words, but you have \(s.left) words left.")
            }
            return L("Limit słów wykorzystany. Szczegóły w aplikacji Głosay.", "Word limit reached. Details in the Glosay app.")
        case .blocked: return CloudClient.blockedText(until: e.message)
        case .network: return L("Brak połączenia z internetem.", "No internet connection.")
        case .server:
            return e.message.hasSuffix("415")
                ? L("Tego formatu nie da się przepisać.", "This format can’t be transcribed.")
                : L("Głosay Cloud nie odpowiedział. Spróbuj ponownie.", "Glosay Cloud didn’t respond. Try again.")
        }
    }

    /// Copies the shared file into our temporary folder (the provider's URL is only valid inside the callback).
    private static func copy(_ p: NSItemProvider) async throws -> (URL, Bool) {
        let type = [UTType.audio, .audiovisualContent, .data].first { p.hasItemConformingToTypeIdentifier($0.identifier) } ?? .data
        return try await withCheckedThrowingContinuation { cont in
            _ = p.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                guard let url else { cont.resume(throwing: error ?? CocoaError(.fileNoSuchFile)); return }
                let name = p.suggestedName.map { n in url.pathExtension.isEmpty || n.hasSuffix("." + url.pathExtension) ? n : n + "." + url.pathExtension } ?? url.lastPathComponent
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + name.replacingOccurrences(of: "/", with: "-"))
                do {
                    try FileManager.default.copyItem(at: url, to: dest)
                    cont.resume(returning: (dest, true))
                } catch { cont.resume(throwing: error) }
            }
        }
    }

    /// Audio track to .m4a (AAC), for formats Mistral doesn't read directly (Voice Memos, videos, .caf…).
    private static func toM4A(_ url: URL) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw CocoaError(.fileReadCorruptFile) }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        export.outputURL = out
        export.outputFileType = .m4a
        await export.export()
        guard export.status == .completed else { throw export.error ?? CocoaError(.fileWriteUnknown) }
        return out
    }
}

struct ShareView: View {
    @ObservedObject var model: ShareModel
    private let paper = Color(DesignTokens.Colors.surface)
    private let sheet = Color(DesignTokens.Colors.surfaceRaised)
    private let ink = Color(DesignTokens.Colors.ink)
    private let muted = Color(DesignTokens.Colors.inkMuted)
    private let listen = Color(DesignTokens.Colors.listen)

    var body: some View {
        NavigationView {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(paper.ignoresSafeArea())
                .navigationTitle(L("Przepisz nagranie", "Transcribe"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(L("Zamknij", "Close")) { model.close() } }
                }
        }
        .navigationViewStyle(.stack)
        .overlay(alignment: .bottom) {
            if let f = model.flash {
                Text(f).font(.subheadline.weight(.semibold)).foregroundColor(Color(DesignTokens.Colors.onBrand))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(ink)).padding(.bottom, 96)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.flash)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            VStack(spacing: 14) {
                ProgressView().tint(listen)
                Text(L("Przepisuję…", "Transcribing…")).foregroundColor(muted)
            }
        case .failed(let message):
            VStack(spacing: 16) {
                Image(systemName: "waveform.slash").font(.system(size: 34)).foregroundColor(muted)
                Text(message).multilineTextAlignment(.center).foregroundColor(ink).padding(.horizontal, 32)
            }
        case .done:
            VStack(spacing: 12) {
                header
                if model.result?.truncated == true {
                    Text(L("Zatrzymano na limicie słów.", "Stopped at your word limit."))
                        .font(.footnote.weight(.semibold)).foregroundColor(muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ScrollView {
                    Text(model.shown)
                        .font(.body).foregroundColor(ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(16)
                }
                .background(RoundedRectangle(cornerRadius: DesignTokens.Radius.lg).fill(sheet))
                actions
            }
            .padding(16)
        }
    }

    private var header: some View {
        HStack {
            if model.result?.clean != nil || model.translation != nil {
                Picker("", selection: $model.showOriginal) {
                    Text(model.translatedTo.map { Languages.name($0) } ?? L("Czytelnie", "Readable")).tag(false)
                    Text(L("Oryginał", "Original")).tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 260)
            }
            Spacer()
            Menu {
                ForEach(model.targets, id: \.self) { lang in
                    Button(Languages.name(lang)) { model.translate(to: lang) }
                }
            } label: {
                if model.translating { ProgressView().tint(listen) } else {
                    Label(L("Przetłumacz", "Translate"), systemImage: "character.bubble").font(.subheadline.weight(.semibold))
                }
            }
            .disabled(model.translating)
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button { model.copy() } label: {
                Label(L("Kopiuj", "Copy"), systemImage: "doc.on.doc").frame(maxWidth: .infinity).frame(height: 48)
            }
            .foregroundColor(Color(DesignTokens.Colors.onBrand))
            .background(Capsule().fill(ink))
            Button { model.saveNote() } label: {
                Label(L("Do notatek", "To Notes"), systemImage: "note.text.badge.plus").frame(maxWidth: .infinity).frame(height: 48)
            }
            .foregroundColor(ink)
            .background(Capsule().stroke(Color(DesignTokens.Colors.lineStrong), lineWidth: 1))
        }
        .font(.body.weight(.semibold))
    }
}
