import XCTest
@testable import GlosCore

final class TextRulesTests: XCTestCase {
    func testRemovesFillers() {
        XCTAssertEqual(TextRules.basic("yyy będę za dziesięć minut"), "Będę za dziesięć minut")
        XCTAssertEqual(TextRules.basic("um so I think it works"), "So I think it works")
        XCTAssertEqual(TextRules.basic("eee, zrobię  to jutro ."), "Zrobię to jutro.")
        XCTAssertEqual(TextRules.basic("ok, eee, mamy to"), "Ok, mamy to")
    }

    func testKeepsRealWords() {
        XCTAssertEqual(TextRules.basic("no dobra, mamy emocje"), "No dobra, mamy emocje")
        XCTAssertEqual(TextRules.basic("umówmy się"), "Umówmy się")
        XCTAssertEqual(TextRules.basic("  yyy  "), "")
    }

    func testPrompt() {
        let p = TextRules.systemPrompt(.email)
        XCTAssertTrue(p.contains("Never translate"))
        XCTAssertTrue(p.contains("Pan/Pani"))
        XCTAssertTrue(p.contains("$1,200"))
    }

    func testRewriteGuard() {
        let base = "Będę za piętnaście minut"
        XCTAssertEqual(TextRules.acceptRewrite(base: base, reply: "\"Będę za 15 minut\""), "Będę za 15 minut")
        XCTAssertEqual(TextRules.acceptRewrite(base: base, reply: "<think>x</think> Będę za 15 minut"), "Będę za 15 minut")
        XCTAssertEqual(TextRules.acceptRewrite(base: base, reply: ""), base)
        XCTAssertEqual(TextRules.acceptRewrite(base: base, reply: "Oto poprawiony tekst, który przygotowałem dla Ciebie zgodnie z zasadami: Będę za piętnaście minut"), base)
    }

    func testSpacing() {
        XCTAssertEqual(TextRules.withLeadingSpace(before: nil, text: "Hej"), "Hej")
        XCTAssertEqual(TextRules.withLeadingSpace(before: "ok ", text: "Hej"), "Hej")
        XCTAssertEqual(TextRules.withLeadingSpace(before: "ok.", text: "Hej"), " Hej")
        XCTAssertEqual(TextRules.withLeadingSpace(before: "ok", text: ", jasne"), ", jasne")
        XCTAssertEqual(TextRules.withLeadingSpace(before: "@", text: "Marta"), "Marta")
    }

    func testWav() {
        let w = Wav.data(samples: [1, -1, 300])
        XCTAssertEqual(w.count, 44 + 6)
        XCTAssertEqual(String(data: w.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: w.subdata(in: 8..<12), encoding: .ascii), "WAVE")
        XCTAssertEqual(w[24], 0x80); XCTAssertEqual(w[25], 0x3E) // 16000
        XCTAssertEqual(w[40], 6)
        XCTAssertEqual(w[44], 1); XCTAssertEqual(w[46], 0xFF); XCTAssertEqual(w[47], 0xFF)
        XCTAssertEqual(Wav.durationMs(sampleCount: 16_000), 1000)
    }
}

/// Answers requests like Głos Cloud would, and records what the client sent.
final class StubProtocol: URLProtocol {
    static var responses: [(Int, String)] = []
    static var requests: [(URLRequest, Data)] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                body.append(buf, count: n)
            }
            stream.close()
        }
        Self.requests.append((request, body))
        let (status, text) = Self.responses.isEmpty ? (500, "{}") : Self.responses.removeFirst()
        let resp = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                   headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class CloudClientTests: XCTestCase {
    var session: URLSession!

    override func setUp() {
        StubProtocol.responses = []
        StubProtocol.requests = []
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        session = URLSession(configuration: cfg)
    }

    func client(_ code: String = "abc") -> CloudClient {
        CloudClient(server: "https://example.test/v1/", code: code, session: session)
    }

    func testTranscribeSendsAudioAndLanguage() async throws {
        StubProtocol.responses = [(200, #"{"text":"  cześć "}"#)]
        let t = try await client(" abc ").transcribe(wav: Wav.data(samples: [0, 0]), language: "pl")
        XCTAssertEqual(t, "cześć")
        let (req, body) = StubProtocol.requests[0]
        XCTAssertEqual(req.url?.absoluteString, "https://example.test/v1/audio/transcriptions")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains("filename=\"audio.wav\""))
        XCTAssertTrue(text.contains("name=\"language\"\r\n\r\npl\r\n"))
    }

    func testDictateRewritesInStyle() async throws {
        StubProtocol.responses = [
            (200, #"{"text":"yyy będę za piętnaście minut"}"#),
            (200, #"{"choices":[{"message":{"content":"Będę za 15 minut"}}]}"#),
        ]
        let out = try await client().dictate(wav: Wav.data(samples: [0]), language: "auto", style: .chat, rewrite: true)
        XCTAssertEqual(out, "Będę za 15 minut")
        let chatBody = try JSONSerialization.jsonObject(with: StubProtocol.requests[1].1) as! [String: Any]
        let messages = chatBody["messages"] as! [[String: String]]
        XCTAssertEqual(messages[1]["content"], "Będę za piętnaście minut")
        XCTAssertTrue(messages[0]["content"]!.contains("Casual chat"))
    }

    func testDictateFastOneRequest() async throws {
        StubProtocol.responses = [(200, #"{"text":"yyy będę za piętnaście minut","rewrite":"Będę za 15 minut"}"#)]
        let out = try await client().dictateFast(wav: Wav.data(samples: [0]), language: "auto", style: .chat, rewrite: true)
        XCTAssertEqual(out, "Będę za 15 minut")
        XCTAssertEqual(StubProtocol.requests.count, 1)
        let body = String(decoding: StubProtocol.requests[0].1, as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"system\""))
    }

    func testDictionarySentAsVocab() async throws {
        StubProtocol.responses = [(200, #"{"text":"Kowalczyk wysłał PR","rewrite":null}"#)]
        let personal = Personal(words: ["Kowalczyk", "Kowalczyk", "PR"], replacements: [("glos", "Głos")])
        XCTAssertEqual(personal.vocab, ["Kowalczyk", "PR", "Głos"])
        _ = try await client().dictateFast(wav: Wav.data(samples: [0]), language: "pl", style: .chat, rewrite: true, personal: personal)
        let body = String(decoding: StubProtocol.requests[0].1, as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"vocab\"\r\n\r\nKowalczyk\nPR\nGłos\r\n"))
    }

    func testDictateFastFallsBackOnOldServer() async throws {
        StubProtocol.responses = [(404, "{}"), (200, #"{"text":"hello there"}"#)]
        let out = try await client().dictateFast(wav: Wav.data(samples: [0]), language: "en", style: .default, rewrite: true)
        XCTAssertEqual(out, "Hello there")
    }

    func testRewriteFailureKeepsTranscript() async throws {
        StubProtocol.responses = [(200, #"{"text":"hello there"}"#), (502, "{}")]
        let out = try await client().dictate(wav: Wav.data(samples: [0]), language: "en", style: .default, rewrite: true)
        XCTAssertEqual(out, "Hello there")
    }

    func testBadCode() async {
        StubProtocol.responses = [(401, #"{"error":"invalid access code"}"#)]
        do { _ = try await client().check(); XCTFail("expected error") } catch let e as CloudError {
            XCTAssertEqual(e.kind, .badCode)
        } catch { XCTFail("wrong error \(error)") }
    }

    func testNoCodeNeverCallsServer() async {
        do { _ = try await client("  ").check(); XCTFail("expected error") } catch let e as CloudError {
            XCTAssertEqual(e.kind, .noCode)
        } catch { XCTFail("wrong error \(error)") }
        XCTAssertTrue(StubProtocol.requests.isEmpty)
    }

    func testCheck() async throws {
        StubProtocol.responses = [(200, #"{"ok":true,"region":"fra1","provider":"mistral"}"#)]
        let s = try await client().check()
        XCTAssertEqual(s, "mistral · fra1")
    }
}

final class PersonalTests: XCTestCase {
    func testSnippetAndReplacements() {
        XCTAssertEqual(TextRules.matchSnippet("Mój adres.", [("mój adres", "ul. Długa 5")]), "ul. Długa 5")
        XCTAssertNil(TextRules.matchSnippet("wyślij mój adres", [("mój adres", "x")]))
        XCTAssertEqual(TextRules.applyReplacements("glos ma pr, a prawo nie", [("glos", "Głos"), ("pr", "PR")]), "Głos ma PR, a prawo nie")
    }

    func testPromptToneAndWords() {
        let p = TextRules.systemPrompt(.chat, tone: .veryCasual, words: ["Kowalczyk", " "])
        XCTAssertTrue(p.contains("Very casual"))
        XCTAssertTrue(p.contains("Kowalczyk."))
    }

    func testStats() {
        let cal = Calendar(identifier: .gregorian)
        let now = cal.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        let day = 86_400.0
        let items = [
            HistoryItem(ts: now.timeIntervalSince1970, app: "WhatsApp", text: "a", words: 40, ms: 15_000),
            HistoryItem(ts: now.timeIntervalSince1970 - day, app: "Gmail", text: "b", words: 80, ms: 30_000),
            HistoryItem(ts: now.timeIntervalSince1970 - 3 * day, app: "", text: "c", words: 20, ms: 10_000),
        ]
        let s = StatsCalc.compute(items, now: now, calendar: cal)
        XCTAssertEqual(s.weekWords, 140)
        XCTAssertEqual(s.streak, 2)
        XCTAssertEqual(s.days[6], 40)
        XCTAssertEqual(s.days[5], 80)
    }

    func testStoreRoundTrip() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = Store(directory: dir)
        store.setEntries([Entry(kind: .word, source: "Kowalczyk"), Entry(kind: .word, source: "kowalczyk"), Entry(kind: .replace, source: "glos", target: "Głos")])
        XCTAssertEqual(store.entries.count, 2)
        XCTAssertEqual(store.personal.replacements.first?.1, "Głos")
        store.addHistory(HistoryItem(ts: 1, app: "x", text: "hej", words: 1, ms: 500))
        XCTAssertEqual(store.history.count, 1)
    }

    func testDictateUsesSnippetAndReplacements() async throws {
        StubProtocol.responses = [(200, #"{"text":"mój adres"}"#)]
        StubProtocol.requests = []
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        let c = CloudClient(server: "https://example.test/v1", code: "c", session: URLSession(configuration: cfg))
        let out = try await c.dictate(wav: Wav.data(samples: [0]), language: "pl", style: .chat, rewrite: true,
                                      personal: Personal(snippets: [("mój adres", "ul. Długa 5")]))
        XCTAssertEqual(out, "ul. Długa 5")
        XCTAssertEqual(StubProtocol.requests.count, 1) // no rewrite call for a snippet
    }
}

final class NoteTests: XCTestCase {
    func testMergeKeepsLatestEdit() {
        let local = [Note(id: "a", text: "new", updated: 20), Note(id: "b", text: "only here", updated: 5)]
        let remote = [Note(id: "a", text: "old", updated: 10), Note(id: "c", text: "from phone", updated: 7)]
        let r = Note.merge(local: local, remote: remote)
        XCTAssertEqual(Set(r.all.map(\.id)), ["a", "b", "c"])
        XCTAssertEqual(r.all.first { $0.id == "a" }?.text, "new")
        XCTAssertEqual(Set(r.push.map(\.id)), ["a", "b"])
    }

    func testRemoteDeletionWins() {
        let local = [Note(id: "a", text: "x", updated: 10)]
        let remote = [Note(id: "a", text: "", updated: 30, deleted: true)]
        let r = Note.merge(local: local, remote: remote)
        XCTAssertEqual(r.all.first?.deleted, true)
        XCTAssertTrue(r.push.isEmpty)
    }

    func testStoreNotes() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = Store(directory: dir)
        store.saveNote(Note(id: "n1", text: "Shopping\nmilk"))
        XCTAssertEqual(store.notes.first?.title, "Shopping")
        store.deleteNote("n1")
        XCTAssertTrue(store.notes.isEmpty)
        XCTAssertEqual(store.allNotes.first?.deleted, true)
    }
}

final class TrimTests: XCTestCase {
    func testTrimsQuietEdges() {
        let quiet = [Int16](repeating: 10, count: 16_000) // 1 s
        let loud = [Int16](repeating: 5_000, count: 8_000) // 0.5 s
        let out = Wav.trimSilence(quiet + loud + quiet)
        XCTAssertLessThan(out.count, 8_000 + 2 * 4_000 + 1_000)
        XCTAssertGreaterThanOrEqual(out.count, 8_000)
        XCTAssertEqual(Wav.trimSilence(quiet).count, quiet.count)
    }
}

final class SegmenterTests: XCTestCase {
    func testCutsInAPauseAfterThreeSeconds() {
        let speech = [Int16](repeating: 4_000, count: 16_000 * 4)
        let pause = [Int16](repeating: 5, count: 8_000)
        let cut = Segmenter.cut(speech + pause + speech)
        XCTAssertNotNil(cut)
        XCTAssertGreaterThanOrEqual(cut!, 16_000 * 4)
        XCTAssertLessThanOrEqual(cut!, 16_000 * 4 + 8_000)
    }

    func testWaitsWhenShortOrNoPause() {
        XCTAssertNil(Segmenter.cut([Int16](repeating: 4_000, count: 16_000 * 2)))
        XCTAssertNil(Segmenter.cut([Int16](repeating: 4_000, count: 16_000 * 5)))
        XCTAssertNil(Segmenter.cut([Int16](repeating: 4_000, count: 16_000 * 11)))
        XCTAssertNotNil(Segmenter.cut([Int16](repeating: 4_000, count: 16_000 * 16)))
    }

    func testDipBetweenWordsIsNotAPause() {
        let speech = [Int16](repeating: 4_000, count: 16_000 * 4)
        let dip = [Int16](repeating: 5, count: 3_200) // 200 ms
        XCTAssertNil(Segmenter.cut(speech + dip + speech))
    }
}

final class RealtimeStreamTests: XCTestCase {
    func testTicketIsReusedUntilItNearlyExpires() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ticket(_ exp: String) -> RealtimeStream.Ticket? {
            RealtimeStream.Ticket.parse(Data(#"{"token":"rt_a","url":"wss://api.mistral.ai/x","expires_at":\#(exp)}"#.utf8))
        }
        XCTAssertEqual(ticket("1800000900")?.usable(at: now), true)
        XCTAssertEqual(ticket("1800000100")?.usable(at: now), false)
        XCTAssertEqual(ticket("null")?.usable(at: now), false)
        XCTAssertEqual(ticket(#""2027-01-15T08:15:00Z""#)?.expires, Date(timeIntervalSince1970: 1_800_000_900))
        XCTAssertEqual(ticket(#""2027-01-15T08:15:00.000Z""#)?.expires, Date(timeIntervalSince1970: 1_800_000_900))
        let cache = RealtimeStream.TicketCache()
        cache.set("a", ticket("1800000900"))
        XCTAssertNotNil(cache.get("a", now: now))
        XCTAssertNil(cache.get("b", now: now))
        XCTAssertNil(cache.get("a", now: now.addingTimeInterval(800)))
    }

    func testTicketOnlyForMistral() {
        let ok = #"{"token":"rt_abc","url":"wss://api.mistral.ai/v1/audio/transcriptions/realtime?model=m","delay_ms":480}"#
        XCTAssertEqual(RealtimeStream.Ticket.parse(Data(ok.utf8))?.token, "rt_abc")
        let evil = #"{"token":"rt_abc","url":"wss://evil.example/v1"}"#
        XCTAssertNil(RealtimeStream.Ticket.parse(Data(evil.utf8)))
        XCTAssertNil(RealtimeStream.Ticket.parse(Data(#"{"error":"streaming off"}"#.utf8)))
    }

    func testSessionUpdate() throws {
        let both = try JSONSerialization.jsonObject(with: Data(RealtimeStream.sessionUpdate(language: "auto", vocab: ["Głos"], delayMs: 480).utf8)) as! [String: Any]
        let s = both["session"] as! [String: Any]
        XCTAssertEqual(both["type"] as? String, "session.update")
        XCTAssertNil(s["language"])
        XCTAssertEqual(s["context_bias"] as? [String], ["Głos"])
        XCTAssertEqual(s["target_streaming_delay_ms"] as? Int, 480)
        let pl = try JSONSerialization.jsonObject(with: Data(RealtimeStream.sessionUpdate(language: "pl", vocab: [], delayMs: 480).utf8)) as! [String: Any]
        XCTAssertEqual((pl["session"] as! [String: Any])["language"] as? String, "pl")
    }

    func testAppendIsLittleEndianBase64() throws {
        let j = try JSONSerialization.jsonObject(with: Data(RealtimeStream.appendMessage([1, -2]).utf8)) as! [String: Any]
        XCTAssertEqual(j["type"] as? String, "input_audio.append")
        XCTAssertEqual(Data(base64Encoded: j["audio"] as! String), Data([0x01, 0x00, 0xFE, 0xFF]))
    }

    func testParseEvents() {
        XCTAssertEqual(RealtimeStream.parse(#"{"type":"transcription.text.delta","text":"Cześć"}"#), .delta("Cześć"))
        XCTAssertEqual(RealtimeStream.parse(#"{"type":"transcription.done","text":"Cześć."}"#), .done("Cześć."))
        XCTAssertEqual(RealtimeStream.parse(#"{"type":"error","error":{"message":"bad"}}"#), .error("bad"))
        XCTAssertEqual(RealtimeStream.parse(#"{"type":"session.created"}"#), .other)
    }
}

final class LanguagesTests: XCTestCase {
    func testDetect() {
        let both = ["pl", "en"]
        XCTAssertEqual(Languages.detect("Cześć, jestem w Bydgoszczy i mam dużo pracy, dziękuję bardzo", among: both), "pl")
        XCTAssertEqual(Languages.detect("Hi, how are you? I will be there at five, thanks", among: both), "en")
        XCTAssertNil(Languages.detect("OK", among: both))
        XCTAssertEqual(Languages.detect("anything", among: ["pl"]), "pl")
    }

    func testHintLearnsMainLanguage() {
        let both = ["pl", "en"]
        // Starts with the first spoken language.
        XCTAssertEqual(Languages.hint(setting: "auto", spoken: both, recent: []), "pl")
        // Mostly English lately → English.
        XCTAssertEqual(Languages.hint(setting: "auto", spoken: both, recent: ["en", "en", "pl", "en"]), "en")
        // Forced language wins.
        XCTAssertEqual(Languages.hint(setting: "en", spoken: both, recent: ["pl", "pl", "pl"]), "en")
        // Only one spoken language.
        XCTAssertEqual(Languages.hint(setting: "auto", spoken: ["en"], recent: ["pl", "pl", "pl"]), "en")
        // The speech model is only forced when there is no doubt.
        XCTAssertEqual(Languages.forModel(setting: "auto", spoken: both), "")
        XCTAssertEqual(Languages.forModel(setting: "auto", spoken: ["pl"]), "pl")
        XCTAssertEqual(Languages.forModel(setting: "de", spoken: both), "de")
    }

    func testRecordKeepsLast20() {
        var r: [String] = []
        for _ in 0..<25 { r = Languages.record("pl", into: r) }
        XCTAssertEqual(r.count, 20)
        XCTAssertEqual(Languages.record(nil, into: ["en"]), ["en"])
    }
}

final class LevelTests: XCTestCase {
    func testLevel() {
        let silence = [Int16](repeating: 0, count: 1600)
        let speech = (0..<1600).map { Int16(sin(Double($0) / 5) * 6000) }
        XCTAssertEqual(silence.withUnsafeBufferPointer { Wav.level($0) }, 0)
        XCTAssertGreaterThan(speech.withUnsafeBufferPointer { Wav.level($0) }, 0.3)
    }

    func testUITextTranslations() {
        XCTAssertEqual(UIText.translate("Cancel", to: "de"), "Abbrechen")
        XCTAssertEqual(UIText.translate("12 of 2,000 words this week", to: "de"), "12 von 2,000 Wörtern diese Woche")
        XCTAssertEqual(UIText.translate("Done · 5 words · 1.2 s", to: "fr"), "Terminé · mots : 5 · 1.2 s")
        XCTAssertEqual(UIText.translate("Dictating 3 days in a row", to: "uk"), "Днів поспіль із диктуванням: 3")
        XCTAssertEqual(UIText.translate("Hello Anna,\nplease find the December invoice attached. Payment is due in 14 days.\nBest regards", to: "de"),
                       "Hallo Anna,\nanbei die Rechnung für Dezember. Zahlbar innerhalb von 14 Tagen.\nViele Grüße")
        XCTAssertEqual(UIText.translate("Not in the table", to: "de"), "Not in the table")
        XCTAssertEqual(UIText.translate("Cancel", to: "xx"), "Cancel")
    }

    func testNewerLanguagesAreDetected() {
        let all = Languages.available
        XCTAssertEqual(Languages.detect("Ich bin in zehn Minuten da, aber wir müssen noch die Präsentation fertig machen", among: all), "de")
        XCTAssertEqual(Languages.detect("Привіт, я буду за десять хвилин, дякую що чекаєте", among: all), "uk")
        XCTAssertEqual(Languages.detect("Ahoj, budu tam za deset minut, ale ještě musím dokončit prezentaci, díky", among: all), "cs")
        XCTAssertEqual(Languages.detect("Ahoj, budem tam o desať minút, ale ešte musím dokončiť prezentáciu, ďakujem", among: all), "sk")
        XCTAssertEqual(Languages.detect("Cześć, będę za dziesięć minut, ale jeszcze muszę skończyć prezentację, dzięki", among: all), "pl")
        XCTAssertEqual(Languages.detect("شنوة أحوالك اليوم؟ نجي بعد عشرة دقايق", among: ["fr", "ar"]), "ar")
        XCTAssertEqual(Languages.detect("Bonjour, je suis en retard, merci", among: ["fr", "ar"]), "fr")
        XCTAssertTrue(TextRules.systemPrompt(.chat, languages: ["ar", "fr"]).contains("Modern Standard Arabic"))
        XCTAssertFalse(TextRules.systemPrompt(.chat, languages: ["pl", "en"]).contains("Arabic"))
        XCTAssertEqual(Languages.name("de", ui: "en"), "German")
        XCTAssertEqual(Languages.name("de", ui: "pl"), "Niemiecki")
    }

    func testWrongLanguageForTheSpokenSet() {
        let mine = ["ar", "fr", "pl", "en"]
        XCTAssertTrue(Languages.isWrongLanguage("hola, no sé si está muy bien para el viernes, gracias", spoken: mine))
        XCTAssertTrue(Languages.isWrongLanguage("ich bin nicht sicher, aber das ist sehr gut, danke", spoken: mine))
        XCTAssertTrue(Languages.isWrongLanguage("तो यह पॉल स्के गो", spoken: mine))
        XCTAssertFalse(Languages.isWrongLanguage("je suis en retard, merci pour la réunion", spoken: mine))
        XCTAssertFalse(Languages.isWrongLanguage("Cześć, będę za dziesięć minut, dzięki", spoken: mine))
        XCTAssertFalse(Languages.isWrongLanguage("شنوة أحوالك اليوم؟ نجي بعد عشرة دقايق", spoken: mine))
        XCTAssertFalse(Languages.isWrongLanguage("ok", spoken: mine))
        XCTAssertTrue(Languages.isWrongLanguage("Привіт, як справи, я буду за десять хвилин", spoken: mine))
        XCTAssertFalse(Languages.isWrongLanguage("Привіт, як справи, я буду за десять хвилин", spoken: ["pl", "uk"]))
    }

    func testOtherLanguageRulesOnlyWhenSpoken() {
        XCTAssertFalse(TextRules.systemPrompt(.chat, languages: ["pl", "en"]).contains("Other languages"))
        XCTAssertTrue(TextRules.systemPrompt(.chat, languages: ["pl", "de"]).contains("Other languages"))
    }

    func testTimingBreakdown() {
        XCTAssertEqual(TextRules.timingBreakdown(serverTiming: "auth;dur=5, plan;dur=20, stt;dur=900, rewrite;dur=1100, total;dur=2050", liveWaitMs: 0, totalMs: 2350),
                       "speech 0.9 · AI 1.1 · net 0.3")
        XCTAssertEqual(TextRules.timingBreakdown(serverTiming: "auth;dur=4, plan;dur=0, stt;dur=0, rewrite;dur=1000, total;dur=1030", liveWaitMs: 400, totalMs: 1600),
                       "live 0.4 · AI 1.0 · net 0.2")
        XCTAssertEqual(TextRules.timingBreakdown(serverTiming: "", liveWaitMs: 0, totalMs: 200), "")
    }

    func testSpeechHintsUseLettersOnly() {
        XCTAssertEqual(Personal.hint("Achref05"), "Achref")
        XCTAssertEqual(Personal.hint("Kowalczyk"), "Kowalczyk")
        XCTAssertNil(Personal.hint("S2S"))
    }

    func testSpokenHashtags() {
        XCTAssertEqual(TextRules.spokenSymbols("Piękny dzień hashtag wakacje hasztag Gdańsk"), "Piękny dzień #wakacje #Gdańsk")
        XCTAssertEqual(TextRules.spokenSymbols("Sunset # beach and 3 # 4"), "Sunset #beach and 3 # 4")
        XCTAssertEqual(TextRules.spokenSymbols("Hashtag. Vacation."), "#Vacation.")
        for (input, expected) in spokenSymbolCases {
            XCTAssertEqual(TextRules.spokenSymbols(input), expected, input)
        }
        // Short streamed messages are finished on the phone, not on the server: the rule must run there too.
        XCTAssertEqual(CloudClient.finish(raw: "Hashtag vacation", rewritten: nil, personal: Personal()), "#vacation")
    }
}

final class SharedAudioTests: XCTestCase {
    func testParsesTranscriptAndCleanVersion() throws {
        let data = Data(#"{"text":" eee cześć, będę za dziesięć minut ","clean":"Cześć, będę za dziesięć minut.","language":"pl","words":7}"#.utf8)
        let r = try CloudClient.parseShared(data)
        XCTAssertEqual(r.text, "eee cześć, będę za dziesięć minut")
        XCTAssertEqual(r.best, "Cześć, będę za dziesięć minut.")
        XCTAssertEqual(r.language, "pl")
    }

    func testFallsBackToPlainTranscript() throws {
        let r = try CloudClient.parseShared(Data(#"{"text":"ok","clean":null,"language":null}"#.utf8))
        XCTAssertEqual(r.best, "ok")
        XCTAssertNil(r.clean)
    }

    func testTruncatedAndShortfall() throws {
        let r = try CloudClient.parseShared(Data(#"{"text":"a b c","clean":null,"language":"pl","truncated":true}"#.utf8))
        XCTAssertTrue(r.truncated)
        let s = CloudClient.shortfall(Data(#"{"error":"not enough words left","estimate":1200,"left":300}"#.utf8))
        XCTAssertEqual(s?.estimate, 1200)
        XCTAssertEqual(s?.left, 300)
        XCTAssertEqual(CloudClient.shortfall(message: "estimate=1200 left=300")?.left, 300)
        XCTAssertNil(CloudClient.shortfall(message: "limit reached"))
        XCTAssertNil(CloudClient.shortfall(Data(#"{"error":"weekly limit reached"}"#.utf8)))
    }

    func testRejectsOtherResponses() {
        XCTAssertThrowsError(try CloudClient.parseShared(Data(#"{"error":"x"}"#.utf8)))
    }
}
