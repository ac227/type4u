import Foundation

let context = TestContext()

print("Trie")
runTrieTests(context)

print("Frequency")
runFrequencyTests(context)

print("Language")
runLanguageTests(context)

print("Pinyin engine")
runPinyinTests(context)

print("English lexicon")
runLexiconTests(context)

print("Punctuation")
runPunctuationTests(context)

print("Candidate pipeline")
runCandidatePipelineTests(context)

print("Memory store")
runMemoryStoreTests(context)

print("Candidate acceptance")
runAcceptanceTests(context)

if context.failures > 0 {
    print("\n\(context.failures) failure(s) across \(context.checks) checks")
    exit(1)
} else {
    print("\nAll \(context.checks) checks passed")
}
