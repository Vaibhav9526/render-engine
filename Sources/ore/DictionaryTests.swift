import Foundation
import OREApp

func dictionaryTests() {
    // Tokenisation on whitespace and .,;:!?"'()[]{}
    check("tokens split on whitespace and the punctuation set", DictationTokens.tokenize("Hi, (there) \"you\": ok?!") == ["Hi", "there", "you", "ok"])

    // Diff: (dictated, field before the edit, field after, expected corrections as original>replacement)
    let cases: [(String, String, String, String, [String])] = [
        ("single-word fix is learned","meet me at the cafe", "Hi. meet me at the cafe now", "Hi. meet me at the cafay now", ["cafe>cafay"]),
        ("insertion is ignored", "meet me at the cafe", "meet me at the cafe", "meet me at the nice cafe", []),
        ("deletion is ignored", "meet me at the cafe", "meet me at the cafe", "meet me at cafe", []),
        ("punctuation-only change is ignored", "meet me at the cafe", "meet me at the cafe", "meet me, at the cafe!", []),
        ("case-only change is ignored", "meet me at the cafe", "meet me at the cafe", "meet me at the Cafe", []),
        ("multi-word rewrite is ignored", "meet me at the cafe", "meet me at the cafe", "meet me at that coffee shop", []),
        ("two words changed at once is ignored", "meet me at the cafe", "meet me at the cafe", "see me at the cafay", []),
        ("replacing text that was not dictated is ignored", "meet me at the cafe", "old note meet me at the cafe", "new note meet me at the cafe", []),
    ]
    for (name, dictated, before, after, expected) in cases {
        let got = DictationTokens.corrections(dictated: dictated, before: before, after: after)
            .map { ($0.original ?? "") + ">" + $0.replacement }
        check("correction diff: \(name)", got == expected)
    }

    // The tracker waits for the text to land, then reports each separate edit.
    var tracker = DictationCorrectionTracker(dictated: "send the report to Kate")
    check("tracker ignores the field until the dictated text is in it", tracker.observe("Dear all,").isEmpty)
    check("tracker takes the first value with the text as its baseline", tracker.observe("Dear all, send the report to Kate").isEmpty)
    check("tracker learns a fixed word", tracker.observe("Dear all, send the report to Cait").map(\.replacement) == ["Cait"])
    check("an unchanged field learns nothing", tracker.observe("Dear all, send the report to Cait").isEmpty)
    check("a second edit is seen on its own", tracker.observe("Dear all, send the summary to Cait").map { ($0.original ?? "") + ">" + $0.replacement } == ["report>summary"])

    // Persistence, permissions, bounds, order.
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ore-dict-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("dictionary.json")
    let store = DictationDictionary(url: url)
    check("a new dictionary is empty", store.list().isEmpty)
    store.add(original: "kate", replacement: "Cait")
    store.add(original: nil, replacement: "ORE")
    check("most recent entry first", store.list().map(\.replacement) == ["ORE", "Cait"])
    store.add(original: "KATE", replacement: "Caitlin")
    check("the same heard word is replaced, not duplicated, and moves to the front", store.list().map(\.replacement) == ["Caitlin", "ORE"])
    check("an empty word and a no-op replacement are refused", !store.add(original: "x", replacement: "  ") && !store.add(original: "Same", replacement: "same"))
    let reopened = DictationDictionary(url: url)
    check("entries survive a restart", reopened.list() == store.list())
    let mode = (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
    check("the dictionary file is readable only by the user", mode == 0o600)
    store.remove(store.list()[0])
    check("remove deletes one entry and persists", store.list().map(\.replacement) == ["ORE"] && DictationDictionary(url: url).list().count == 1)
    for index in 0..<250 { store.add(original: "heard\(index)", replacement: "W\(index)") }
    check("the dictionary is bounded to 200 entries, newest kept", store.list().count == 200 && store.list()[0].replacement == "W249"
          && DictationDictionary(url: url).list().count == 200)

    // Replacement pass.
    let learned = [DictionaryEntry(original: "kate", replacement: "Cait"), DictionaryEntry(original: "cooper nettys", replacement: "kubernetes"),
                   DictionaryEntry(original: "ore", replacement: "ORE")]
    check("a heard word is replaced", DictationText.prepare("tell kate now", replacing: learned) == "tell Cait now")
    check("only whole words are touched", DictationText.prepare("katelyn and skate and more ore-free", replacing: learned) == "katelyn and skate and more ORE-free")
    check("capitalisation of the heard word is kept", DictationText.prepare("Kate left", replacing: learned) == "Cait left"
          && DictationText.prepare("Cooper nettys is hard", replacing: learned) == "Kubernetes is hard"
          && DictationText.prepare("KATE left", replacing: learned) == "CAIT left")
    check("punctuation next to a word does not block it", DictationText.prepare("Thanks, kate.", replacing: learned) == "Thanks, Cait.")
    check("a vocabulary word with no heard form replaces nothing", DictationText.prepare("hello", replacing: [DictionaryEntry(original: nil, replacement: "Hola")]) == "hello")
    check("without a dictionary the text is as before", DictationText.prepare("tell kate now") == "tell kate now")

    // Question flow: the decision that picks streamed text, the batch fallback, or nothing.
    check("a streamed question uses its text", QuestionTranscription.decide(streamed: " What is 42? ", pcmBytes: 64_000) == .text("What is 42?"))
    check("a failed stream (nil) falls back to uploading the recording", QuestionTranscription.decide(streamed: nil, pcmBytes: 64_000) == .batch)
    check("an empty stream result falls back to uploading the recording", QuestionTranscription.decide(streamed: "  ", pcmBytes: 64_000) == .batch)
    check("under a quarter second of audio is dropped, as the old recorder did", QuestionTranscription.decide(streamed: "hi", pcmBytes: 7_999) == .tooShort
          && QuestionTranscription.decide(streamed: nil, pcmBytes: 0) == .tooShort)
    check("a quarter second of audio is kept", QuestionTranscription.decide(streamed: nil, pcmBytes: 8_000) == .batch)

    // The voice's lead: beats every 4.4 s against 2.4 s sentences (a slow stream) hold the first sentence until three beats are in;
    // a fast stream starts at once; the end of the stream or the 6 s cap always starts it.
    let slow2 = VoiceLead.ready(closedAt: [0, 4.4], lengths: [2.4], waited: 1, streamEnded: false)
    let slow3 = VoiceLead.ready(closedAt: [0, 4.4, 8.8], lengths: [2.4], waited: 3, streamEnded: false)
    let fast = VoiceLead.ready(closedAt: [0, 0.6], lengths: [2.4], waited: 0.1, streamEnded: false)
    check("voice lead: a slow stream holds the first sentence until enough beats are in; a fast one, its end or the cap start it",
          !slow2 && slow3 && fast && !VoiceLead.ready(closedAt: [0], lengths: [], waited: 1, streamEnded: false)
            && VoiceLead.ready(closedAt: [0], lengths: [], waited: 6, streamEnded: false)
            && VoiceLead.ready(closedAt: [0], lengths: [], waited: 0, streamEnded: true))
}
