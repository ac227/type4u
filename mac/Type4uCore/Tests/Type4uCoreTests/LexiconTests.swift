import Foundation
@testable import Type4uCore

func runLexiconTests(_ t: TestContext) {
    t.run("English lexicon loads words") {
        let lexicon = EnglishLexicon()
        t.check(lexicon.wordCount > 10_000, "words = \(lexicon.wordCount)")
    }

    t.run("English prefix matching") {
        let lexicon = EnglishLexicon()
        let hel = lexicon.prefixMatches("hel", limit: 8).map(\.text)
        t.check(hel.contains("hello"), "hel → \(hel)")
        t.check(hel.first == "help", "hel → \(hel)")

        t.check(lexicon.prefixMatches("api", limit: 8).first?.text == "api")
        t.check(lexicon.prefixMatches("github", limit: 8).first?.text == "github")
        t.check(lexicon.prefixMatches("swift", limit: 8).contains { $0.text == "swift" })
    }

    t.run("English prefix rejects unusable queries") {
        let lexicon = EnglishLexicon()
        t.check(lexicon.prefixMatches("a", limit: 8).isEmpty)
        t.check(lexicon.prefixMatches("", limit: 8).isEmpty)
        t.check(lexicon.prefixMatches("Ni", limit: 8).isEmpty)
        t.check(lexicon.prefixMatches("zzzzzz", limit: 8).isEmpty)
    }
}
