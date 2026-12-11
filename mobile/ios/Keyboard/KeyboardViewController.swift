import GlosCore
import UIKit

/// The Głos keyboard for iPhone: hold the microphone, speak, release. The Głos app does the listening
/// (iOS keyboards can't use the microphone) and sends the finished text back here.
final class KeyboardViewController: UIInputViewController {
    private enum State { case idle, listening, writing }

    private var state = State.idle
    private var tapMode = false
    private var pressAt = Date()
    private var lastResultId = 0
    private var lastInserted: String?
    private var levelTimer: Timer?
    private var timeout: Timer?
    private var idleTimer: Timer?
    private var deleteTimer: Timer?

    private let status = UILabel()
    private let langChip = UIButton(type: .system)
    private let undoChip = UIButton(type: .system)
    private let mic = UIButton(type: .custom)
    private let wave = WaveView()
    private let globe = UIButton(type: .system)

    private let brand = UIColor(red: 51 / 255, green: 85 / 255, blue: 255 / 255, alpha: 1)
    private let accent = UIColor(red: 125 / 255, green: 147 / 255, blue: 255 / 255, alpha: 1)

    override func viewDidLoad() {
        super.viewDidLoad()
        lastResultId = Shared.resultId
        buildUI()
        DarwinBus.observe(DarwinBus.done) { [weak self] in Task { @MainActor in self?.receiveResult() } }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateLanguageChip()
        showIdle()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        globe.isHidden = !needsInputModeSwitchKey
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if state == .listening { DarwinBus.post(DarwinBus.cancel); state = .idle }
        levelTimer?.invalidate(); timeout?.invalidate(); deleteTimer?.invalidate()
    }

    // MARK: UI

    private func buildUI() {
        let root = view!
        let heightConstraint = root.heightAnchor.constraint(equalToConstant: 262)
        heightConstraint.priority = .defaultHigh
        heightConstraint.isActive = true

        status.font = .systemFont(ofSize: 13)
        status.textColor = .secondaryLabel
        status.textAlignment = .center
        status.numberOfLines = 2
        status.adjustsFontSizeToFitWidth = true
        status.minimumScaleFactor = 0.8
        status.isUserInteractionEnabled = true
        status.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(statusTapped)))

        styleChip(langChip)
        langChip.addTarget(self, action: #selector(cycleLanguage), for: .touchUpInside)
        styleChip(undoChip)
        undoChip.setTitle(L("Cofnij", "Undo"), for: .normal)
        undoChip.isHidden = true
        undoChip.addTarget(self, action: #selector(undo), for: .touchUpInside)

        let top = UIStackView(arrangedSubviews: [langChip, status, undoChip])
        top.axis = .horizontal
        top.spacing = 8
        top.alignment = .center
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)

        mic.backgroundColor = brand
        mic.layer.cornerRadius = 46
        mic.tintColor = .white
        mic.setImage(UIImage(systemName: "mic.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)), for: .normal)
        mic.accessibilityLabel = L("Mikrofon: przytrzymaj i mów", "Microphone: hold to talk")
        mic.addTarget(self, action: #selector(micDown), for: .touchDown)
        mic.addTarget(self, action: #selector(micUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        let micArea = UIView()
        wave.translatesAutoresizingMaskIntoConstraints = false
        mic.translatesAutoresizingMaskIntoConstraints = false
        micArea.addSubview(wave)
        micArea.addSubview(mic)
        NSLayoutConstraint.activate([
            wave.leadingAnchor.constraint(equalTo: micArea.leadingAnchor),
            wave.trailingAnchor.constraint(equalTo: micArea.trailingAnchor),
            wave.centerYAnchor.constraint(equalTo: micArea.centerYAnchor),
            wave.heightAnchor.constraint(equalToConstant: 64),
            mic.centerXAnchor.constraint(equalTo: micArea.centerXAnchor),
            mic.centerYAnchor.constraint(equalTo: micArea.centerYAnchor),
            mic.widthAnchor.constraint(equalToConstant: 92),
            mic.heightAnchor.constraint(equalToConstant: 92),
        ])

        globe.setImage(UIImage(systemName: "globe"), for: .normal)
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        let comma = key(",", #selector(typeKey(_:)))
        let space = key(L("spacja", "space"), #selector(spaceKey))
        space.titleLabel?.font = .systemFont(ofSize: 15)
        space.setTitleColor(.secondaryLabel, for: .normal)
        let period = key(".", #selector(typeKey(_:)))
        let question = key("?", #selector(typeKey(_:)))
        let backspace = key("", nil)
        backspace.setImage(UIImage(systemName: "delete.left"), for: .normal)
        backspace.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        backspace.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        let enter = key("", #selector(returnKey))
        enter.setImage(UIImage(systemName: "return"), for: .normal)
        enter.backgroundColor = brand
        enter.tintColor = .white
        for b in [globe, backspace] { styleKey(b, alt: true) }

        let bottom = UIStackView(arrangedSubviews: [globe, comma, space, period, question, backspace, enter])
        bottom.axis = .horizontal
        bottom.spacing = 6
        bottom.distribution = .fill
        for (v, w) in [(globe, 1.3), (comma, 1.0), (period, 1.0), (question, 1.0), (backspace, 1.4), (enter, 1.4)] as [(UIView, CGFloat)] {
            v.widthAnchor.constraint(equalTo: comma.widthAnchor, multiplier: w).isActive = (v !== comma)
        }
        space.widthAnchor.constraint(equalTo: comma.widthAnchor, multiplier: 3.4).isActive = true

        let stack = UIStackView(arrangedSubviews: [top, micArea, bottom])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -6),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -4),
            top.heightAnchor.constraint(equalToConstant: 34),
            bottom.heightAnchor.constraint(equalToConstant: 48),
        ])
    }

    private func key(_ title: String, _ action: Selector?) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 22)
        b.setTitleColor(.label, for: .normal)
        styleKey(b, alt: false)
        if let action { b.addTarget(self, action: action, for: .touchUpInside) }
        b.addTarget(self, action: #selector(click), for: .touchDown)
        return b
    }

    private func styleKey(_ b: UIButton, alt: Bool) {
        b.backgroundColor = alt ? UIColor.systemGray4 : UIColor { $0.userInterfaceStyle == .dark ? .systemGray2 : .white }
        b.tintColor = .label
        b.layer.cornerRadius = 8
        b.layer.shadowColor = UIColor.black.cgColor
        b.layer.shadowOpacity = 0.18
        b.layer.shadowOffset = CGSize(width: 0, height: 1)
        b.layer.shadowRadius = 0
    }

    private func styleChip(_ b: UIButton) {
        b.titleLabel?.font = .systemFont(ofSize: 13, weight: .bold)
        b.setTitleColor(.label, for: .normal)
        b.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? .systemGray3 : .white }
        b.layer.cornerRadius = 15
        b.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        b.setContentHuggingPriority(.required, for: .horizontal)
        b.setContentCompressionResistancePriority(.required, for: .horizontal)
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
            setStatus(L("Słucham… stuknij, by skończyć", "Listening… tap to finish"))
        } else {
            finish()
        }
    }

    private func startListening() {
        if !hasFullAccess {
            setStatus(L("Włącz „Pełny dostęp” dla Głosu w Ustawieniach (stuknij)", "Turn on “Full Access” for Głos in Settings (tap)"))
            return
        }
        if Shared.code.isEmpty {
            setStatus(L("Dodaj kod dostępu w aplikacji Głos (stuknij)", "Add your access code in the Głos app (tap)"))
            return
        }
        guard Shared.sessionAlive else {
            // The app must be running to listen. Open it; the person comes back with “◀”.
            setStatus(L("Otwieram Głos… potem wróć tutaj przyciskiem ◀", "Opening Głos… then come back with ◀"))
            openApp()
            return
        }
        Shared.style = styleForField()
        lastResultId = Shared.resultId
        lastInserted = nil
        undoChip.isHidden = true
        DarwinBus.post(DarwinBus.start)
        state = .listening
        mic.backgroundColor = .black
        mic.layer.borderColor = accent.cgColor
        mic.layer.borderWidth = 4
        mic.setImage(UIImage(systemName: "stop.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .bold)), for: .normal)
        wave.active = true
        setStatus(L("Słucham… puść, by skończyć", "Listening… release to finish"))
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self] _ in
            self?.wave.push(CGFloat(Shared.level))
        }
        timeout = Timer.scheduledTimer(withTimeInterval: 110, repeats: false) { [weak self] _ in self?.finish() }
    }

    private func finish() {
        guard state == .listening else { return }
        levelTimer?.invalidate(); timeout?.invalidate()
        DarwinBus.post(DarwinBus.stop)
        state = .writing
        resetMic()
        mic.alpha = 0.55
        setStatus(L("Piszę…", "Writing…"))
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        timeout = Timer.scheduledTimer(withTimeInterval: 40, repeats: false) { [weak self] _ in
            guard let self, self.state == .writing else { return }
            self.state = .idle
            self.flash(L("Głos nie odpowiedział. Spróbuj ponownie", "Głos didn't respond. Try again"))
        }
    }

    private func receiveResult() {
        guard Shared.resultId != lastResultId else { return }
        lastResultId = Shared.resultId
        guard state == .writing else { return }
        timeout?.invalidate()
        state = .idle
        let text = Shared.result
        let err = Shared.error
        if !text.isEmpty {
            let toInsert = TextRules.withLeadingSpace(before: textDocumentProxy.documentContextBeforeInput, text: text)
            textDocumentProxy.insertText(toInsert)
            lastInserted = toInsert
            undoChip.isHidden = false
            let n = TextRules.wordCount(text)
            flash(L("Gotowe · \(n) \(polishWords(n))", "Done · \(n) word\(n == 1 ? "" : "s")"), seconds: 6)
            return
        }
        switch err {
        case "short": flash(L("Przytrzymaj trochę dłużej, gdy mówisz", "Hold a little longer while you speak"))
        case "silence", "": flash(L("Nic nie usłyszałem. Spróbuj ponownie", "Didn't hear anything. Try again"))
        case "nocode", "badcode": setStatus(L("Kod dostępu nie działa. Sprawdź go w aplikacji Głos (stuknij)", "Access code not accepted. Check it in the Głos app (tap)"))
        case "toolong": flash(L("Za długie nagranie. Mów krócej niż 2 minuty", "Recording too long. Keep it under 2 minutes"))
        case "limit": flash(L("Limit wyczerpany. Spróbuj później", "Limit reached. Try again later"))
        case "offline": flash(L("Brak połączenia. Sprawdź internet", "No connection. Check the internet"))
        default: flash(L("Głos Cloud nie odpowiedział. Spróbuj ponownie", "Głos Cloud didn't respond. Try again"))
        }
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

    // MARK: keys

    @objc private func click() { UIDevice.current.playInputClick() }

    @objc private func typeKey(_ sender: UIButton) {
        guard let t = sender.title(for: .normal) else { return }
        clearUndo()
        textDocumentProxy.insertText(t)
    }

    @objc private func spaceKey() { clearUndo(); textDocumentProxy.insertText(" ") }
    @objc private func returnKey() { clearUndo(); textDocumentProxy.insertText("\n") }

    @objc private func deleteDown() {
        clearUndo()
        textDocumentProxy.deleteBackward()
        var delay = 0.4
        func schedule() {
            deleteTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                self?.textDocumentProxy.deleteBackward()
                delay = max(0.04, delay * 0.8)
                schedule()
            }
        }
        schedule()
    }

    @objc private func deleteUp() { deleteTimer?.invalidate(); deleteTimer = nil }

    @objc private func undo() {
        guard let t = lastInserted else { return }
        if textDocumentProxy.documentContextBeforeInput?.hasSuffix(t) == true {
            for _ in 0..<t.count { textDocumentProxy.deleteBackward() }
        }
        clearUndo()
        flash(L("Usunięto", "Removed"))
    }

    @objc private func cycleLanguage() {
        Shared.language = ["auto": "pl", "pl": "en"][Shared.language] ?? "auto"
        updateLanguageChip()
    }

    @objc private func statusTapped() {
        if !hasFullAccess || Shared.code.isEmpty { openApp() }
    }

    // MARK: helpers

    private func clearUndo() { lastInserted = nil; undoChip.isHidden = true }

    private func updateLanguageChip() {
        langChip.setTitle(["pl": "PL", "en": "EN"][Shared.language] ?? "PL+EN", for: .normal)
    }

    private func resetMic() {
        mic.backgroundColor = brand
        mic.layer.borderWidth = 0
        mic.alpha = 1
        mic.setImage(UIImage(systemName: "mic.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)), for: .normal)
        wave.active = false
    }

    private func showIdle() {
        guard state == .idle else { return }
        resetMic()
        if !hasFullAccess {
            status.text = L("Włącz „Pełny dostęp” dla Głosu w Ustawieniach", "Turn on “Full Access” for Głos in Settings")
        } else if Shared.code.isEmpty {
            status.text = L("Dodaj kod dostępu w aplikacji Głos (stuknij)", "Add your access code in the Głos app (tap)")
        } else {
            status.text = Shared.sessionAlive
                ? L("Przytrzymaj i mów albo stuknij, by zacząć", "Hold to talk, or tap to start")
                : L("Stuknij mikrofon, by włączyć Głos", "Tap the microphone to start Głos")
        }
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

/// Voice level bars on both sides of the microphone.
final class WaveView: UIView {
    private var levels = [CGFloat](repeating: 0, count: 12)
    var active = false { didSet { levels = levels.map { _ in 0 }; setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func push(_ level: CGFloat) {
        levels.insert(level, at: 0)
        levels.removeLast()
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let color = active ? UIColor(red: 125 / 255, green: 147 / 255, blue: 255 / 255, alpha: 1) : UIColor.tertiaryLabel
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(4)
        ctx.setLineCap(.round)
        let cx = bounds.midX, cy = bounds.midY
        for (i, l) in levels.enumerated() {
            let h = max(2, l * bounds.height * 0.42)
            let dx = 62 + CGFloat(i) * 11
            if cx - dx < 6 { break }
            for x in [cx - dx, cx + dx] {
                ctx.move(to: CGPoint(x: x, y: cy - h))
                ctx.addLine(to: CGPoint(x: x, y: cy + h))
            }
        }
        ctx.strokePath()
    }
}
