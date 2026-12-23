import GlosCore
import UIKit

/// The Glosay keyboard for iPhone: a full keyboard with a microphone in the top bar.
/// Hold the microphone and speak (or tap it to start and tap again to finish). The keyboard records in place
/// (`WebMic`); if that isn't possible on this phone, the Glosay app's background session does the listening.
final class KeyboardViewController: UIInputViewController, KeysViewDelegate {
    private enum State { case idle, listening, writing }
    private enum Shift { case off, once, locked }

    private var state = State.idle
    private var tapMode = false
    private var pressAt = Date()
    private var lastResultId = 0
    private var lastInserted: String?
    private var levelTimer: Timer?
    private var timeout: Timer?
    private var idleTimer: Timer?
    private var shift = Shift.once
    private var lastShiftTap = Date.distantPast
    private var releasedAt = Date()
    private var lastSpaceAt = Date.distantPast

    private let toolbar = UIView()
    private let status = UILabel()
    private let langChip = UIButton(type: .system)
    private let undoChip = UIButton(type: .system)
    /// "Insert": a dictation that finished while the keyboard was away (screen off, app switch).
    private let pendingChip = UIButton(type: .system)
    private let mic = UIButton(type: .custom)
    private let keys = KeysView()
    private let panel = ListeningPanel()
    private let webMic = WebMic()
    private let inPlace = InPlaceDictation()
    private var usingInPlace = false
    /// In-keyboard recording failed once on this phone: use the app's session until the keyboard reloads.
    private var webMicBroken = false

    override func viewDidLoad() {
        super.viewDidLoad()
        lastResultId = Shared.resultId
        buildUI()
        DarwinBus.observe(DarwinBus.done) { [weak self] in Task { @MainActor in self?.receiveResult() } }
        DarwinBus.observe(DarwinBus.partial) { [weak self] in Task { @MainActor in self?.showPartial() } }
        webMic.onSamples = { [weak self] chunk, peak in self?.inPlace.add(chunk, peak: peak) }
        webMic.onStarted = { [weak self] in
            guard let self, self.state == .listening else { return }
            self.panel.setLabel(self.tapMode ? L("Słucham… stuknij ✓, gdy skończysz", "Listening… tap ✓ when you’re done")
                                             : L("Słucham… puść, by skończyć", "Listening… release to finish"))
        }
        webMic.onFailed = { [weak self] _ in self?.inPlaceFailed() }
        inPlace.onText = { [weak self] text in
            guard let self, self.state == .listening || self.state == .writing else { return }
            self.panel.setCaption(text.trimmingCharacters(in: .whitespaces))
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateLanguageChip()
        keys.showsGlobe = needsInputModeSwitchKey
        keys.mode = .letters
        updateReturnKey()
        updateAutoShift()
        showIdle()
        checkPending()
        if Shared.sessionAlive { DarwinBus.post(DarwinBus.warm) }
        if hasFullAccess && !webMicBroken { webMic.prepare(in: view) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // iOS holds back touches near the screen edges for its own swipe gestures (home bar, app switching).
        // In a keyboard that delays, and sometimes loses, taps on the outer keys and the bottom row.
        var v: UIView? = view
        while let current = v {
            current.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
            v = current.superview
        }
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
        // Never come back with the keys switched off (they are off only while listening or writing).
        if state == .idle { showKeys() }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        keys.showsGlobe = needsInputModeSwitchKey
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // The screen turned off or the person switched apps mid-dictation: finish the dictation and keep
        // the text, so the keyboard can offer it when it comes back (it used to be thrown away).
        if state == .listening || state == .writing {
            if usingInPlace {
                if state == .listening {
                    webMic.stop()
                    let style = Shared.style
                    Task { @MainActor in
                        let (text, _) = await self.inPlace.finish(style: style)
                        if !text.isEmpty { Shared.pendingText = text }
                    }
                }
            } else {
                if state == .listening { DarwinBus.post(DarwinBus.stop) }
                Shared.keepResultAfterId = lastResultId
            }
            state = .idle; showKeys()
        }
        webMic.stop()
        levelTimer?.invalidate(); timeout?.invalidate()
        keys.cancelTouches()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        updateReturnKey()
        updateAutoShift()
    }

    // MARK: UI

    private func buildUI() {
        let root = view!
        let height = root.heightAnchor.constraint(equalToConstant: 270)
        height.priority = .defaultHigh
        height.isActive = true

        status.font = .systemFont(ofSize: 13, weight: .medium)
        status.textColor = .secondaryLabel
        status.textAlignment = .center
        status.numberOfLines = 1
        status.adjustsFontSizeToFitWidth = true
        status.minimumScaleFactor = 0.6
        status.isUserInteractionEnabled = true
        status.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(statusTapped)))

        styleChip(langChip)
        langChip.addTarget(self, action: #selector(cycleLanguage), for: .touchUpInside)
        styleChip(undoChip)
        undoChip.setTitle(L("Cofnij", "Undo"), for: .normal)
        undoChip.isHidden = true
        undoChip.addTarget(self, action: #selector(undo), for: .touchUpInside)
        styleChip(pendingChip)
        pendingChip.setTitle(L("Wstaw", "Insert"), for: .normal)
        pendingChip.isHidden = true
        pendingChip.addTarget(self, action: #selector(insertPending), for: .touchUpInside)

        mic.layer.cornerRadius = 18
        mic.accessibilityLabel = L("Mikrofon: przytrzymaj i mów", "Microphone: hold to talk")
        mic.addTarget(self, action: #selector(micDown), for: .touchDown)
        mic.addTarget(self, action: #selector(micUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        resetMic()

        for v in [langChip, status, undoChip, pendingChip, mic] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            toolbar.addSubview(v)
        }
        NSLayoutConstraint.activate([
            langChip.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 8),
            langChip.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),
            langChip.heightAnchor.constraint(equalToConstant: 30),
            mic.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor, constant: -8),
            mic.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),
            mic.widthAnchor.constraint(equalToConstant: 36),
            mic.heightAnchor.constraint(equalToConstant: 36),
            undoChip.trailingAnchor.constraint(equalTo: mic.leadingAnchor, constant: -8),
            undoChip.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),
            undoChip.heightAnchor.constraint(equalToConstant: 30),
            pendingChip.trailingAnchor.constraint(equalTo: mic.leadingAnchor, constant: -8),
            pendingChip.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),
            pendingChip.heightAnchor.constraint(equalToConstant: 30),
            status.leadingAnchor.constraint(equalTo: langChip.trailingAnchor, constant: 8),
            status.trailingAnchor.constraint(equalTo: undoChip.leadingAnchor, constant: -8),
            status.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),
        ])

        keys.delegate = self
        panel.alpha = 0
        panel.isHidden = true
        panel.cancel.addTarget(self, action: #selector(cancelListening), for: .touchUpInside)
        panel.done.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)

        for v in [toolbar, panel, keys] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        // Keys sit above the toolbar in z-order so key previews can overlap it.
        root.bringSubviewToFront(keys)
        root.bringSubviewToFront(panel)
        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            toolbar.topAnchor.constraint(equalTo: root.topAnchor, constant: 2),
            toolbar.heightAnchor.constraint(equalToConstant: 44),
            keys.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            keys.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            keys.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            keys.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -2),
            panel.leadingAnchor.constraint(equalTo: keys.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: keys.trailingAnchor),
            panel.topAnchor.constraint(equalTo: keys.topAnchor),
            panel.bottomAnchor.constraint(equalTo: keys.bottomAnchor),
        ])
    }

    private func styleChip(_ b: UIButton) {
        b.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        b.setTitleColor(.label, for: .normal)
        b.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.06) }
        b.layer.cornerRadius = 15
        b.contentEdgeInsets = UIEdgeInsets(top: 4, left: 12, bottom: 4, right: 12)
        b.setContentHuggingPriority(.required, for: .horizontal)
        b.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func showPanel() {
        panel.isHidden = false
        UIView.animate(withDuration: 0.16) { self.panel.alpha = 1; self.keys.alpha = 0 }
        keys.cancelTouches()
        keys.isUserInteractionEnabled = false
    }

    private func showKeys() {
        keys.isUserInteractionEnabled = true
        UIView.animate(withDuration: 0.16, animations: { self.panel.alpha = 0; self.keys.alpha = 1 }) { _ in
            if self.state == .idle { self.panel.isHidden = true }
        }
    }

    // MARK: microphone

    @objc private func micDown() {
        switch state {
        case .writing: return
        case .listening: if tapMode { finish() }
        case .idle:
            pressAt = Date()
            tapMode = false
            startListening()
        }
    }

    @objc private func micUp() {
        guard state == .listening, !tapMode else { return }
        if Date().timeIntervalSince(pressAt) < 0.35 {
            tapMode = true
            panel.setLabel(L("Słucham… stuknij ✓, gdy skończysz", "Listening… tap ✓ when you’re done"))
        } else {
            finish()
        }
    }

    @objc private func doneTapped() { finish() }

    @objc private func cancelListening() {
        guard state == .listening else { return }
        levelTimer?.invalidate(); timeout?.invalidate()
        if usingInPlace { webMic.stop(); inPlace.cancel() } else { DarwinBus.post(DarwinBus.cancel) }
        state = .idle
        resetMic()
        showKeys()
        flash(L("Anulowano", "Cancelled"))
    }

    private func startListening() {
        if !hasFullAccess {
            flash(L("Włącz „Pełny dostęp” dla Głosay w Ustawieniach", "Turn on “Full Access” for Glosay in Settings"), seconds: 5)
            return
        }
        if !Account.shared.ready {
            setStatus(L("Zaloguj się w aplikacji Głosay (stuknij)", "Sign in in the Glosay app (tap)"))
            return
        }
        if !Shared.sessionAlive && !webMicBroken {
            // Record right here in the keyboard, like the system dictation.
            usingInPlace = true
            Shared.style = styleForField()
            beginListeningUI(L("Chwileczkę…", "One moment…"))
            inPlace.begin()
            webMic.prepare(in: view)
            webMic.start()
            return
        }
        guard Shared.sessionAlive else {
            // The app must be running to listen. Open it; the person comes back with “◀”.
            setStatus(L("Mikrofon był wyłączony. Otwieram Głosay: stuknij ◀ w rogu, by wrócić", "The mic was off. Opening Glosay: tap ◀ in the corner to come back"))
            openApp()
            return
        }
        usingInPlace = false
        Shared.style = styleForField()
        DarwinBus.post(DarwinBus.start)
        beginListeningUI(L("Słucham… puść, by skończyć", "Listening… release to finish"))
    }

    private func beginListeningUI(_ label: String) {
        Shared.keepResultAfterId = -1
        pendingChip.isHidden = true
        lastResultId = Shared.resultId
        lastInserted = nil
        undoChip.isHidden = true
        state = .listening
        mic.backgroundColor = UIColor(DesignTokens.Colors.record)
        mic.tintColor = .white
        mic.setImage(UIImage(systemName: "stop.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)), for: .normal)
        setStatus("")
        panel.showListening(label)
        showPanel()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.panel.push(CGFloat(self.usingInPlace ? min(1, self.inPlace.level * 2.5) : Shared.level))
        }
        timeout = Timer.scheduledTimer(withTimeInterval: 110, repeats: false) { [weak self] _ in self?.finish() }
    }

    private func finish() {
        guard state == .listening else { return }
        levelTimer?.invalidate(); timeout?.invalidate()
        if usingInPlace { webMic.stop() } else { DarwinBus.post(DarwinBus.stop) }
        releasedAt = Date()
        state = .writing
        resetMic()
        mic.alpha = 0.4
        panel.showWriting(L("Piszę…", "Writing…"))
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // Slow answer: give the keys back after 15 s instead of locking the keyboard. The dictation keeps going,
        // and its text is offered with the "ready" chip when it arrives.
        timeout = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            guard let self, self.state == .writing else { return }
            if !self.usingInPlace { Shared.keepResultAfterId = self.lastResultId }
            self.state = .idle
            self.showKeys()
            self.flash(L("Trwa dłużej niż zwykle. Możesz pisać, tekst pojawi się, gdy będzie gotowy",
                         "Taking longer than usual. You can type; your text will be offered when it’s ready"), seconds: 5)
        }
        if usingInPlace {
            let style = Shared.style
            Task { @MainActor in
                let (text, err) = await self.inPlace.finish(style: style)
                guard self.state == .writing else {
                    if !text.isEmpty { Shared.pendingText = text; self.checkPending() }
                    return
                }
                self.handleResult(text, err)
            }
        }
    }

    /// In-keyboard recording isn't possible on this phone: fall back to the Glosay app's background session.
    private func inPlaceFailed() {
        webMicBroken = true
        webMic.tearDown()
        guard usingInPlace, state == .listening else { return }
        levelTimer?.invalidate(); timeout?.invalidate()
        inPlace.cancel()
        state = .idle
        resetMic()
        showKeys()
        if Shared.sessionAlive {
            flash(L("Stuknij mikrofon jeszcze raz", "Tap the mic again"))
        } else {
            setStatus(L("Otwieram Głosay, by włączyć mikrofon: stuknij ◀ w rogu, by wrócić", "Opening Glosay to turn on the mic: tap ◀ in the corner to come back"))
            openApp()
        }
    }

    private func receiveResult() {
        if Shared.keepResultAfterId >= 0 { checkPending(); return }
        guard Shared.resultId != lastResultId else { return }
        lastResultId = Shared.resultId
        guard state == .writing, !usingInPlace else { return }
        handleResult(Shared.result, Shared.error)
    }

    private func handleResult(_ text: String, _ err: String) {
        timeout?.invalidate()
        state = .idle
        showKeys()
        if !text.isEmpty {
            let toInsert = TextRules.withLeadingSpace(before: textDocumentProxy.documentContextBeforeInput, text: text)
            textDocumentProxy.insertText(toInsert)
            lastInserted = toInsert
            undoChip.isHidden = false
            let n = TextRules.wordCount(text)
            // Release-to-text time, so testers can see and report how fast it is.
            let ms = Int(Date().timeIntervalSince(releasedAt) * 1000)
            Shared.lastLatencyMs = ms
            var secs = String(format: "%.1f s", Double(ms) / 1000)
            // Where the time went (live words, speech, AI clean-up, network), so slow steps show up in tests.
            let parts = TextRules.timingBreakdown(serverTiming: Shared.lastServerTiming, liveWaitMs: Shared.lastLiveWaitMs, totalMs: ms)
            if !parts.isEmpty { secs += " (\(parts))" }
            flash(L("Gotowe · \(n) \(polishWords(n)) · \(secs)", "Done · \(n) word\(n == 1 ? "" : "s") · \(secs)"), seconds: 8)
            updateAutoShift()
            return
        }
        switch err {
        case "short": flash(L("Przytrzymaj trochę dłużej, gdy mówisz", "Hold a little longer while you speak"))
        case "silence", "": flash(L("Nic nie usłyszałem. Spróbuj ponownie", "Didn't hear anything. Try again"))
        case "nocode", "badcode": setStatus(L("Zaloguj się ponownie w aplikacji Głosay (stuknij)", "Sign in again in the Glosay app (tap)"))
        case "toolong": flash(L("Za długie nagranie. Mów krócej niż 2 minuty", "Too long. Keep it under 2 minutes"))
        case "limit": flash(L("Limit słów wykorzystany. Szczegóły w aplikacji Głosay → Konto", "Word limit reached. See the Glosay app → Account"), seconds: 6)
        case "blocked": setStatus(CloudClient.blockedText())
        case "offline": flash(L("Brak połączenia. Sprawdź internet", "No connection. Check the internet"))
        default: flash(L("Głosay Cloud nie odpowiedział. Spróbuj ponownie", "Glosay Cloud didn't respond. Try again"))
        }
    }

    /// Live dictation: shows the words recognised so far while the person is still speaking.
    private func showPartial() {
        guard state == .listening || state == .writing else { return }
        if Shared.partial.isEmpty {
            if state == .listening && Shared.noLivePreview {
                panel.setHint(L("Podgląd na żywo niedostępny. Tekst pojawi się po ✓", "Live preview unavailable. Your text appears after ✓"))
            }
            return
        }
        panel.setCaption(Shared.partial)
    }

    private func polishWords(_ n: Int) -> String {
        if n == 1 { return "słowo" }
        let d = n % 10, h = n % 100
        return (2...4).contains(d) && !(12...14).contains(h) ? "słowa" : "słów"
    }

    /// iOS doesn't tell keyboards which app they're in, so the style comes from the field itself.
    private func styleForField() -> TextRules.Style {
        guard Shared.rewrite else { return .default }
        // Messaging apps show a "Send" return key; that's the clearest hint we get.
        return textDocumentProxy.returnKeyType == .send ? .chat : .default
    }

    private func openApp() {
        guard let url = URL(string: "glos://session") else { return }
        var responder: UIResponder? = self
        while let r = responder {
            if let app = r as? UIApplication {
                app.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = r.next
        }
    }

    // MARK: keys (KeysViewDelegate)

    func keyClick() { UIDevice.current.playInputClick() }

    func keyInsert(_ text: String) {
        clearUndo()
        textDocumentProxy.insertText(text)
        if shift == .once { shift = .off }
        // Like the iPhone keyboard: an apostrophe takes you back to letters.
        if keys.mode != .letters, text == "'" { keys.mode = .letters }
        updateAutoShift()
    }

    func keyDelete() {
        clearUndo()
        textDocumentProxy.deleteBackward()
        updateAutoShift()
    }

    func keySpace() {
        clearUndo()
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        // Double space types a period, like the iPhone keyboard.
        if Date().timeIntervalSince(lastSpaceAt) < 0.4, before.hasSuffix(" "),
           let prev = before.dropLast().last, prev.isLetter || prev.isNumber {
            textDocumentProxy.deleteBackward()
            textDocumentProxy.insertText(". ")
            lastSpaceAt = .distantPast
        } else {
            textDocumentProxy.insertText(" ")
            lastSpaceAt = Date()
        }
        if keys.mode != .letters { keys.mode = .letters }
        updateAutoShift()
    }

    func keyReturn() {
        clearUndo()
        textDocumentProxy.insertText("\n")
        updateAutoShift()
    }

    func keyShift() {
        let now = Date()
        if now.timeIntervalSince(lastShiftTap) < 0.3 && shift == .once {
            shift = .locked
        } else {
            shift = shift == .off ? .once : .off
        }
        lastShiftTap = now
        applyShift()
    }

    func keyMoveCursor(_ offset: Int) {
        textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
    }

    func keyGlobe(_ view: UIView, _ event: UIEvent) {
        handleInputModeList(from: view, with: event)
    }

    private func updateAutoShift() {
        guard shift != .locked else { return applyShift() }
        shift = shouldAutoCapitalize() ? .once : .off
        applyShift()
    }

    private func applyShift() {
        switch shift {
        case .off: keys.shift = .off
        case .once: keys.shift = .on
        case .locked: keys.shift = .locked
        }
    }

    private func shouldAutoCapitalize() -> Bool {
        let type = textDocumentProxy.autocapitalizationType ?? .sentences
        if type == .none { return false }
        if type == .allCharacters { return true }
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        if before.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        guard let last = before.last, last.isWhitespace else { return false }
        if type == .words { return true }
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        if before.last == "\n" { return true }
        guard let end = trimmed.last else { return true }
        return ".!?".contains(end)
    }

    private func updateReturnKey() {
        switch textDocumentProxy.returnKeyType ?? .default {
        case .send: keys.returnKey = (L("Wyślij", "send"), true)
        case .go: keys.returnKey = (L("Idź", "go"), true)
        case .search, .google, .yahoo: keys.returnKey = (L("Szukaj", "search"), true)
        case .done: keys.returnKey = (L("Gotowe", "done"), true)
        case .next: keys.returnKey = (L("Dalej", "next"), false)
        case .join: keys.returnKey = (L("Dołącz", "join"), true)
        default: keys.returnKey = (nil, false)
        }
    }

    // MARK: chips and status

    /// Shows "Insert" when a dictation finished while the keyboard was away. Kept for 10 minutes.
    private func checkPending() {
        let after = Shared.keepResultAfterId
        if after >= 0, Shared.resultId != after {
            Shared.keepResultAfterId = -1
            lastResultId = Shared.resultId
            if !Shared.result.isEmpty { Shared.pendingText = Shared.result }
        }
        let text = Shared.pendingText
        guard !text.isEmpty, state == .idle else { pendingChip.isHidden = true; return }
        guard Date().timeIntervalSince1970 - Shared.pendingAt < 600 else { Shared.pendingText = ""; pendingChip.isHidden = true; return }
        undoChip.isHidden = true
        pendingChip.isHidden = false
        setStatus(L("Ostatnie dyktowanie czeka", "Your last dictation is ready"))
    }

    @objc private func insertPending() {
        let text = Shared.pendingText
        Shared.pendingText = ""
        pendingChip.isHidden = true
        guard !text.isEmpty else { return }
        let toInsert = TextRules.withLeadingSpace(before: textDocumentProxy.documentContextBeforeInput, text: text)
        textDocumentProxy.insertText(toInsert)
        lastInserted = toInsert
        undoChip.isHidden = false
        flash(L("Wstawiono", "Inserted"), seconds: 3)
    }

    @objc private func undo() {
        guard let t = lastInserted else { return }
        if textDocumentProxy.documentContextBeforeInput?.hasSuffix(t) == true {
            for _ in 0..<t.count { textDocumentProxy.deleteBackward() }
        }
        clearUndo()
        flash(L("Usunięto", "Removed"))
    }

    @objc private func cycleLanguage() {
        // Automatic → each spoken language (forced) → automatic.
        let order = ["auto"] + Shared.spokenLanguages
        let i = order.firstIndex(of: Shared.language) ?? 0
        Shared.language = order[(i + 1) % order.count]
        updateLanguageChip()
    }

    @objc private func statusTapped() {
        if !hasFullAccess || !Account.shared.ready || !Shared.sessionAlive { openApp() }
    }

    private func clearUndo() {
        guard lastInserted != nil else { return }
        lastInserted = nil
        undoChip.isHidden = true
    }

    private func updateLanguageChip() {
        langChip.setTitle(Shared.language == "auto" ? "Auto" : Shared.language.uppercased(), for: .normal)
    }

    private func resetMic() {
        let dark = traitCollection.userInterfaceStyle == .dark
        mic.backgroundColor = dark ? .white : .black
        mic.tintColor = dark ? .black : .white
        mic.alpha = 1
        mic.setImage(UIImage(systemName: "mic.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)), for: .normal)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if state == .idle { resetMic() }
    }

    private func showIdle() {
        guard state == .idle else { return }
        resetMic()
        // Self-heal: idle always means typable keys.
        if !keys.isUserInteractionEnabled || !panel.isHidden { showKeys() }
        if !hasFullAccess {
            status.text = L("Włącz „Pełny dostęp” dla Głosay", "Turn on “Full Access” for Glosay")
        } else if !Account.shared.ready {
            status.text = L("Zaloguj się w aplikacji Głosay", "Sign in in the Glosay app")
        } else {
            status.text = Shared.sessionAlive ? "" : L("Stuknij mikrofon, by włączyć Głosay", "Tap the mic to start Glosay")
        }
        if !pendingChip.isHidden { status.text = L("Ostatnie dyktowanie czeka", "Your last dictation is ready") }
    }

    private func setStatus(_ text: String) {
        idleTimer?.invalidate()
        status.text = text
    }

    private func flash(_ text: String, seconds: TimeInterval = 2.8) {
        setStatus(text)
        if state == .idle { resetMic() }
        idleTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.showIdle() }
    }
}

// MARK: - Listening panel

/// Covers the keys while Glosay listens or writes: a live waveform, cancel and done.
final class ListeningPanel: UIView {
    let wave = WaveView()
    let cancel = UIButton(type: .system)
    let done = UIButton(type: .custom)
    private let label = UILabel()
    /// Live caption: the words recognised so far, large, in place of the waveform.
    private let caption = UILabel()
    private let miniWave = WaveView()
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        caption.font = .systemFont(ofSize: 19, weight: .medium)
        caption.textColor = .label
        caption.textAlignment = .center
        caption.numberOfLines = 3
        caption.lineBreakMode = .byTruncatingHead
        caption.isHidden = true
        miniWave.isHidden = true

        cancel.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)), for: .normal)
        cancel.tintColor = .label
        cancel.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.14) : UIColor(white: 0, alpha: 0.07) }
        cancel.layer.cornerRadius = 26
        cancel.accessibilityLabel = L("Anuluj", "Cancel")

        done.setImage(UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .bold)), for: .normal)
        done.layer.cornerRadius = 26
        done.accessibilityLabel = L("Gotowe", "Done")

        for v in [wave, caption, miniWave, label, cancel, done, spinner] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            wave.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            wave.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            wave.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -28),
            wave.heightAnchor.constraint(equalToConstant: 72),
            caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            caption.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            caption.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            caption.bottomAnchor.constraint(lessThanOrEqualTo: cancel.topAnchor, constant: -10),
            miniWave.leadingAnchor.constraint(equalTo: cancel.trailingAnchor, constant: 12),
            miniWave.trailingAnchor.constraint(equalTo: done.leadingAnchor, constant: -12),
            miniWave.centerYAnchor.constraint(equalTo: cancel.centerYAnchor),
            miniWave.heightAnchor.constraint(equalToConstant: 36),
            spinner.centerXAnchor.constraint(equalTo: wave.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: wave.centerYAnchor),
            cancel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            cancel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
            cancel.widthAnchor.constraint(equalToConstant: 52),
            cancel.heightAnchor.constraint(equalToConstant: 52),
            done.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            done.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
            done.widthAnchor.constraint(equalToConstant: 52),
            done.heightAnchor.constraint(equalToConstant: 52),
            label.leadingAnchor.constraint(equalTo: cancel.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: done.leadingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: cancel.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setLabel(_ text: String) { label.text = text }

    /// Shows the live caption; the waveform shrinks into the bottom bar.
    func setCaption(_ text: String) {
        guard !text.isEmpty else { return }
        caption.text = text
        caption.textColor = .label
        caption.font = .systemFont(ofSize: 19, weight: .medium)
        caption.isHidden = false
        wave.isHidden = true
        if !spinner.isAnimating {
            miniWave.isHidden = false
            miniWave.active = true
            label.isHidden = true
        }
    }

    /// A quiet note in place of the live words (they will come after ✓). The level meter keeps moving.
    func setHint(_ text: String) {
        guard caption.isHidden || isHint else { return }
        setCaption(text)
        caption.textColor = .secondaryLabel
        caption.font = .systemFont(ofSize: 15, weight: .regular)
    }

    private var isHint: Bool { !caption.isHidden && caption.textColor == .secondaryLabel }

    /// The level meter that is currently visible.
    func push(_ level: CGFloat) {
        if miniWave.isHidden { wave.push(level) } else { miniWave.push(level) }
    }

    private func resetCaption() {
        caption.text = nil
        caption.isHidden = true
        miniWave.isHidden = true
        miniWave.active = false
        label.isHidden = false
    }

    func showListening(_ text: String) {
        let dark = traitCollection.userInterfaceStyle == .dark
        done.backgroundColor = dark ? .white : .black
        done.tintColor = dark ? .black : .white
        resetCaption()
        label.text = text
        wave.isHidden = false
        wave.active = true
        spinner.stopAnimating()
        cancel.isHidden = false
        done.isHidden = false
    }

    func showWriting(_ text: String) {
        label.text = text
        label.isHidden = false
        miniWave.isHidden = true
        wave.active = false
        wave.isHidden = true
        // The "appears after ✓" note has done its job; show the spinner instead.
        if isHint { resetCaption() }
        // Keep the live caption visible while the final text is written.
        if caption.isHidden { spinner.startAnimating() } else { spinner.stopAnimating() }
        cancel.isHidden = true
        done.isHidden = true
    }
}

/// Voice level bars, newest in the middle, spreading out to both sides.
final class WaveView: UIView {
    private var levels = [CGFloat](repeating: 0, count: 24)
    var active = false { didSet { levels = levels.map { _ in 0 }; setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func push(_ level: CGFloat) {
        // Ease toward the new level so the bars move smoothly.
        let eased = (levels.first ?? 0) * 0.35 + level * 0.65
        levels.insert(eased, at: 0)
        levels.removeLast()
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.setStrokeColor(UIColor.label.withAlphaComponent(active ? 0.9 : 0.25).cgColor)
        ctx.setLineWidth(4)
        ctx.setLineCap(.round)
        let cx = bounds.midX, cy = bounds.midY
        let step: CGFloat = 9
        for (i, l) in levels.enumerated() {
            let fade = 1 - CGFloat(i) / CGFloat(levels.count) * 0.5
            let h = max(2, min(1, l) * bounds.height * 0.46 * fade)
            let dx = CGFloat(i) * step
            if cx - dx < 2 { break }
            for x in (i == 0 ? [cx] : [cx - dx, cx + dx]) {
                ctx.move(to: CGPoint(x: x, y: cy - h))
                ctx.addLine(to: CGPoint(x: x, y: cy + h))
            }
        }
        ctx.strokePath()
    }
}

// MARK: - Keys

protocol KeysViewDelegate: AnyObject {
    func keyClick()
    func keyInsert(_ text: String)
    func keyDelete()
    func keySpace()
    func keyReturn()
    func keyShift()
    func keyMoveCursor(_ offset: Int)
    func keyGlobe(_ view: UIView, _ event: UIEvent)
}

/// A full keyboard drawn in one view, so there are no dead gaps between keys and fast typing rolls over.
final class KeysView: UIView {
    enum Mode { case letters, numbers, symbols }
    enum ShiftLook { case off, on, locked }

    enum Kind: Equatable {
        case char(String), shift, delete, mode(Mode), space, ret, globe
    }

    struct Key {
        let kind: Kind
        let width: CGFloat // in letter-key widths; 0 = take the remaining space
    }

    weak var delegate: KeysViewDelegate?

    var mode = Mode.letters { didSet { if mode != oldValue { rebuild() } } }
    var shift = ShiftLook.on { didSet { if shift != oldValue { refreshLabels() } } }
    var showsGlobe = false { didSet { if showsGlobe != oldValue { rebuild() } } }
    var returnKey: (title: String?, prominent: Bool) = (nil, false) { didSet { refreshLabels() } }

    /// Long-press alternatives, Polish letters first.
    private static let alternates: [String: [String]] = [
        "a": ["ą", "à", "á"], "c": ["ć", "č", "ç"], "e": ["ę", "é", "è"], "l": ["ł"], "n": ["ń", "ñ"],
        "o": ["ó", "ö", "ô"], "s": ["ś", "š", "ß"], "z": ["ż", "ź", "ž"], "u": ["ü", "ú"],
        "$": ["zł", "€", "£"], ".": ["…"], "-": ["–", "—"], "\"": ["„", "”", "“"], "'": ["’", "‘"],
        "?": ["¿"], "!": ["¡"], "0": ["°"],
    ]

    private var rows: [[Key]] = []
    private var caps: [[KeyCap]] = []
    private let preview = KeyPreview()
    private let altsView = AltsView()

    private var activeTouch: UITouch?
    private struct Pos: Equatable { let r: Int; let c: Int }
    private var activeKey: Pos?
    private var longPress: Timer?
    private var repeatTimer: Timer?
    private var spaceStartX: CGFloat = 0
    private var cursorSteps = 0
    private var cursorMode = false

    private let sidePad: CGFloat = 3
    private let gap: CGFloat = 6
    private let rowGap: CGFloat = 11
    private let topPad: CGFloat = 6

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        clipsToBounds = false
        preview.isHidden = true
        altsView.isHidden = true
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: layout

    private func layoutRows() -> [[Key]] {
        let ch = { (s: String) in Key(kind: .char(s), width: 1) }
        var bottom: [Key] = []
        switch mode {
        case .letters: bottom.append(Key(kind: .mode(.numbers), width: 1.3))
        case .numbers, .symbols: bottom.append(Key(kind: .mode(.letters), width: 1.3))
        }
        if showsGlobe { bottom.append(Key(kind: .globe, width: 1.3)) }
        bottom.append(Key(kind: .space, width: 0))
        bottom.append(Key(kind: .ret, width: 2.4))

        switch mode {
        case .letters:
            return [
                "qwertyuiop".map { ch(String($0)) },
                "asdfghjkl".map { ch(String($0)) },
                [Key(kind: .shift, width: 1.35)] + "zxcvbnm".map { ch(String($0)) } + [Key(kind: .delete, width: 1.35)],
                bottom,
            ]
        case .numbers:
            return [
                "1234567890".map { ch(String($0)) },
                ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""].map(ch),
                [Key(kind: .mode(.symbols), width: 1.35)] + [".", ",", "?", "!", "'"].map { Key(kind: .char($0), width: 1.4) } + [Key(kind: .delete, width: 1.35)],
                bottom,
            ]
        case .symbols:
            return [
                ["[", "]", "{", "}", "#", "%", "^", "*", "+", "="].map(ch),
                ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"].map(ch),
                [Key(kind: .mode(.numbers), width: 1.35)] + [".", ",", "?", "!", "'"].map { Key(kind: .char($0), width: 1.4) } + [Key(kind: .delete, width: 1.35)],
                bottom,
            ]
        }
    }

    private func rebuild() {
        cancelTouches()
        caps.flatMap { $0 }.forEach { $0.removeFromSuperview() }
        rows = layoutRows()
        caps = rows.map { row in row.map { key in
            let cap = KeyCap()
            cap.special = !Self.isCharacter(key.kind) && key.kind != .space
            addSubview(cap)
            return cap
        } }
        addSubview(preview)
        addSubview(altsView)
        refreshLabels()
        setNeedsLayout()
    }

    private static func isCharacter(_ k: Kind) -> Bool { if case .char = k { return true }; return false }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !rows.isEmpty else { return }
        let w = bounds.width - sidePad * 2
        let unit = (w - gap * 9) / 10
        let keyH = (bounds.height - topPad - rowGap * CGFloat(rows.count - 1) - 4) / CGFloat(rows.count)
        for (r, row) in rows.enumerated() {
            let y = topPad + CGFloat(r) * (keyH + rowGap)
            let fixed = row.reduce(CGFloat(0)) { $0 + ($1.width > 0 ? $1.width * unit : 0) } + gap * CGFloat(row.count - 1)
            let flexCount = row.filter { $0.width == 0 }.count
            let flexW = flexCount > 0 ? max(unit, (w - fixed) / CGFloat(flexCount)) : 0
            let widths = row.map { $0.width > 0 ? $0.width * unit : flexW }
            var frames: [CGRect] = []
            let first = row.first.map { !Self.isCharacter($0.kind) } ?? false
            let last = row.last.map { !Self.isCharacter($0.kind) } ?? false
            if flexCount == 0 && row.count > 2 && first && last {
                // Shift and delete hug the edges; the letters stay centred.
                let midWidths = widths.dropFirst().dropLast()
                let midTotal = midWidths.reduce(0, +) + gap * CGFloat(midWidths.count - 1)
                var x = sidePad + (w - midTotal) / 2
                frames.append(CGRect(x: sidePad, y: y, width: widths[0], height: keyH))
                for mw in midWidths { frames.append(CGRect(x: x, y: y, width: mw, height: keyH)); x += mw + gap }
                frames.append(CGRect(x: sidePad + w - widths[widths.count - 1], y: y, width: widths[widths.count - 1], height: keyH))
            } else {
                let total = widths.reduce(0, +) + gap * CGFloat(row.count - 1)
                var x = sidePad + max(0, (w - total) / 2)
                for kw in widths { frames.append(CGRect(x: x, y: y, width: kw, height: keyH)); x += kw + gap }
            }
            for (c, f) in frames.enumerated() { caps[r][c].frame = f }
        }
    }

    private func refreshLabels() {
        for (r, row) in rows.enumerated() {
            for (c, key) in row.enumerated() {
                let cap = caps[r][c]
                cap.prominent = false
                switch key.kind {
                case .char(let s): cap.set(text: display(s), size: s.count > 1 ? 18 : 25)
                case .shift:
                    cap.set(image: shift == .locked ? "capslock.fill" : shift == .on ? "shift.fill" : "shift")
                    cap.special = shift == .off
                case .delete: cap.set(image: "delete.left")
                case .mode(let m):
                    cap.set(text: m == .letters ? "ABC" : m == .numbers ? "123" : "#+=", size: 16)
                case .space: cap.set(text: L("Głosay", "Glosay"), size: 15, dim: true)
                case .ret:
                    if let t = returnKey.title { cap.set(text: t, size: 16) } else { cap.set(image: "return.left") }
                    cap.prominent = returnKey.prominent
                case .globe: cap.set(image: "globe")
                }
            }
        }
    }

    private func display(_ s: String) -> String {
        mode == .letters && shift != .off ? s.uppercased() : s
    }

    // MARK: touches

    private func keyAt(_ p: CGPoint) -> Pos? {
        var best: Pos?
        var bestD = CGFloat.greatestFiniteMagnitude
        for (r, row) in caps.enumerated() {
            for (c, cap) in row.enumerated() {
                let f = cap.frame.insetBy(dx: -gap / 2, dy: -rowGap / 2)
                if f.contains(p) { return Pos(r: r, c: c) }
                let dx = max(f.minX - p.x, 0, p.x - f.maxX), dy = max(f.minY - p.y, 0, p.y - f.maxY)
                let d = dx * dx + dy * dy
                if d < bestD { bestD = d; best = Pos(r: r, c: c) }
            }
        }
        return bestD < 900 ? best : nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            // A second finger lands: finish the first key now (fast typing rolls over).
            if activeTouch != nil { commit() }
            guard let pos = keyAt(t.location(in: self)) else { continue }
            activeTouch = t
            activeKey = pos
            begin(pos.r, pos.c, event)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = activeTouch, touches.contains(t), let pos = activeKey else { return }
        let r = pos.r, c = pos.c
        let p = t.location(in: self)
        let kind = rows[r][c].kind
        if !altsView.isHidden {
            altsView.select(at: convert(p, to: altsView).x)
            return
        }
        switch kind {
        case .space:
            let dx = p.x - spaceStartX
            if !cursorMode && abs(dx) > 14 { cursorMode = true; longPress?.invalidate(); caps[r][c].set(text: "", size: 15) }
            if cursorMode {
                let steps = Int(dx / 9)
                if steps != cursorSteps { delegate?.keyMoveCursor(steps - cursorSteps); cursorSteps = steps }
            }
        case .globe:
            if let event { delegate?.keyGlobe(self, event) }
        case .char:
            // Slide to a neighbouring key, like the system keyboard.
            if let next = keyAt(p), next != pos, Self.isCharacter(rows[next.r][next.c].kind) {
                end(r, c, commit: false)
                activeKey = next
                begin(next.r, next.c, nil, quiet: true)
            }
        default: break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = activeTouch, touches.contains(t) else { return }
        if let pos = activeKey, rows[pos.r][pos.c].kind == .globe, let event { delegate?.keyGlobe(self, event) }
        commit()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = activeTouch, touches.contains(t) else { return }
        cancelTouches()
    }

    func cancelTouches() {
        if let pos = activeKey, pos.r < caps.count, pos.c < caps[pos.r].count { end(pos.r, pos.c, commit: false) }
        activeTouch = nil
        activeKey = nil
    }

    private func commit() {
        if let pos = activeKey { end(pos.r, pos.c, commit: true) }
        activeTouch = nil
        activeKey = nil
    }

    private func begin(_ r: Int, _ c: Int, _ event: UIEvent?, quiet: Bool = false) {
        let cap = caps[r][c]
        cap.pressed = true
        if !quiet { delegate?.keyClick() }
        switch rows[r][c].kind {
        case .char(let s):
            preview.show(display(s), over: cap.frame)
            bringSubviewToFront(preview)
            if let alts = Self.alternates[s.lowercased()] {
                longPress = Timer.scheduledTimer(withTimeInterval: 0.38, repeats: false) { [weak self] _ in
                    guard let self else { return }
                    self.preview.isHidden = true
                    let shown = self.mode == .letters && self.shift != .off ? alts.map { $0.uppercased() } : alts
                    self.altsView.show([self.display(s)] + shown, over: cap.frame, in: self.bounds)
                    self.bringSubviewToFront(self.altsView)
                }
            }
        case .delete:
            delegate?.keyDelete()
            var delay = 0.45
            func schedule() {
                repeatTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                    self?.delegate?.keyDelete()
                    delay = max(0.05, delay * 0.75)
                    schedule()
                }
            }
            schedule()
        case .shift:
            delegate?.keyShift()
        case .space:
            spaceStartX = activeTouch?.location(in: self).x ?? 0
            cursorSteps = 0
            cursorMode = false
        case .globe:
            if let event { delegate?.keyGlobe(self, event) }
        default: break
        }
    }

    private func end(_ r: Int, _ c: Int, commit: Bool) {
        longPress?.invalidate(); longPress = nil
        repeatTimer?.invalidate(); repeatTimer = nil
        let cap = caps[r][c]
        cap.pressed = false
        preview.isHidden = true
        let alt = altsView.isHidden ? nil : altsView.selected
        altsView.isHidden = true
        let kind = rows[r][c].kind
        if kind == .space && cursorMode {
            cursorMode = false
            refreshLabels()
            return
        }
        guard commit else { return }
        switch kind {
        case .char(let s): delegate?.keyInsert(alt ?? display(s))
        case .space: delegate?.keySpace()
        case .ret: delegate?.keyReturn()
        case .mode(let m): mode = m
        default: break
        }
    }
}

/// One key.
final class KeyCap: UIView {
    private let label = UILabel()
    private let icon = UIImageView()
    private var dim = false

    var special = false { didSet { refresh() } }
    var prominent = false { didSet { refresh() } }
    var pressed = false { didSet { refresh() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 6
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0
        label.textAlignment = .center
        icon.contentMode = .center
        for v in [label, icon] { addSubview(v) }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds
        icon.frame = bounds
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 6).cgPath
    }

    func set(text: String, size: CGFloat, dim: Bool = false) {
        label.text = text
        label.font = .systemFont(ofSize: size, weight: size > 20 ? .regular : .medium)
        label.isHidden = false
        icon.isHidden = true
        self.dim = dim
        refresh()
    }

    func set(image: String) {
        icon.image = UIImage(systemName: image, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular))
        icon.isHidden = false
        label.isHidden = true
        dim = false
        refresh()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        refresh()
    }

    private func refresh() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let k = DesignTokens.Keyboard.self
        let normal = UIColor(rgb: dark ? k.key.dark : k.key.light)
        let alt = UIColor(rgb: dark ? k.keyAlt.dark : k.keyAlt.light)
        let blue = UIColor(rgb: dark ? k.action.dark : k.action.light)
        if prominent {
            backgroundColor = pressed ? (dark ? normal : alt) : blue
            // White on cobalt in light mode, ink on light cobalt in dark mode (contrast, design/tokens.json).
            let on = pressed ? UIColor.label : UIColor(rgb: dark ? k.onAction.dark : k.onAction.light)
            label.textColor = on
            icon.tintColor = on
        } else {
            let base = special ? alt : normal
            backgroundColor = pressed ? (special ? normal : alt) : base
            label.textColor = dim ? .secondaryLabel : .label
            icon.tintColor = .label
        }
    }
}

/// The enlarged letter shown above a pressed key.
final class KeyPreview: UIView {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 8
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1)
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 32)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ text: String, over key: CGRect) {
        backgroundColor = UIColor(DesignTokens.Keyboard.key)
        label.text = text
        label.textColor = .label
        frame = CGRect(x: key.minX - 6, y: key.minY - key.height - 8, width: key.width + 12, height: key.height + 4)
        label.frame = bounds
        isHidden = false
    }
}

/// Long-press alternatives (ą, ę, ł…). Slide to pick, release to type.
final class AltsView: UIView {
    private var labels: [UILabel] = []
    private var options: [String] = []
    private(set) var selected: String?
    private var index = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 10
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ opts: [String], over key: CGRect, in bounds: CGRect) {
        labels.forEach { $0.removeFromSuperview() }
        options = opts
        let cellW = max(36, key.width + 4)
        let w = cellW * CGFloat(opts.count) + 8
        var x = key.midX - cellW / 2 - 4
        x = min(max(2, x), bounds.width - w - 2)
        frame = CGRect(x: x, y: key.minY - key.height - 10, width: w, height: key.height + 6)
        backgroundColor = UIColor(DesignTokens.Keyboard.key)
        labels = opts.enumerated().map { i, s in
            let l = UILabel(frame: CGRect(x: 4 + CGFloat(i) * cellW, y: 3, width: cellW, height: key.height))
            l.text = s
            l.textAlignment = .center
            l.font = .systemFont(ofSize: s.count > 1 ? 20 : 26)
            l.layer.cornerRadius = 6
            l.clipsToBounds = true
            addSubview(l)
            return l
        }
        // Start on the first alternative (the plain letter stays one slide away).
        highlight(opts.count > 1 ? 1 : 0)
        isHidden = false
    }

    func select(at x: CGFloat) {
        guard !labels.isEmpty else { return }
        let cellW = labels[0].bounds.width
        highlight(min(max(0, Int((x - 4) / cellW)), labels.count - 1))
    }

    private func highlight(_ i: Int) {
        index = i
        selected = options.indices.contains(i) ? options[i] : nil
        for (j, l) in labels.enumerated() {
            l.backgroundColor = j == i ? UIColor(DesignTokens.Keyboard.action) : .clear
            l.textColor = j == i ? UIColor(DesignTokens.Keyboard.onAction) : .label
        }
    }
}
