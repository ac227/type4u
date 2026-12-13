import Type4uCore

func runAcceptanceTests(_ context: TestContext) {
    context.run("partial pinyin keeps the unconsumed remainder") {
        let result = CandidateAcceptance.apply(
            text: "nihao",
            caret: 5,
            query: "nihao",
            candidate: Candidate(
                text: "你",
                source: .pinyin,
                score: 0.75,
                frequency: 1,
                consumed: "ni"
            )
        )
        context.check(result.text == "你hao", "text: \(result.text)")
        context.check(result.caret == 4, "caret: \(result.caret)")
        context.check(result.leftover == "hao", "leftover: \(result.leftover)")
        context.check(result.consumedLength == 2, "consumed: \(result.consumedLength)")
    }

    context.run("full pinyin consumes the whole query") {
        let result = CandidateAcceptance.apply(
            text: "nihao",
            caret: 5,
            query: "nihao",
            candidate: Candidate(
                text: "你好",
                source: .pinyin,
                score: 0.85,
                frequency: 1,
                consumed: "nihao"
            )
        )
        context.check(result.text == "你好", "text: \(result.text)")
        context.check(result.caret == 2, "caret: \(result.caret)")
        context.check(result.leftover.isEmpty, "leftover: \(result.leftover)")
    }

    context.run("continuing from the leftover commits the rest") {
        let result = CandidateAcceptance.apply(
            text: "你hao",
            caret: 4,
            query: "hao",
            candidate: Candidate(
                text: "好",
                source: .pinyin,
                score: 0.75,
                frequency: 1,
                consumed: "hao"
            )
        )
        context.check(result.text == "你好", "text: \(result.text)")
        context.check(result.caret == 2, "caret: \(result.caret)")
        context.check(result.before == "你", "before: \(result.before)")
    }

    context.run("preserves surrounding text and captures context") {
        let result = CandidateAcceptance.apply(
            text: "hello nihao world",
            caret: 11,
            query: "nihao",
            candidate: Candidate(
                text: "你好",
                source: .learned,
                score: 0.8,
                frequency: 3,
                consumed: "nihao"
            )
        )
        context.check(result.text == "hello 你好 world", "text: \(result.text)")
        context.check(result.caret == 8, "caret: \(result.caret)")
        context.check(result.context == "hello ", "context: \(result.context)")
    }

    context.run("missing consumed consumes the full query") {
        let result = CandidateAcceptance.apply(
            text: "abc def",
            caret: 7,
            query: "def",
            candidate: Candidate(
                text: "DEF",
                source: .rule,
                score: 0.6,
                frequency: 1,
                consumed: nil
            )
        )
        context.check(result.text == "abc DEF", "text: \(result.text)")
        context.check(result.caret == 7, "caret: \(result.caret)")
    }

    context.run("caret is clamped to the buffer") {
        let result = CandidateAcceptance.apply(
            text: "nihao",
            caret: 99,
            query: "nihao",
            candidate: Candidate(
                text: "你好",
                source: .pinyin,
                score: 0.85,
                frequency: 1,
                consumed: "nihao"
            )
        )
        context.check(result.text == "你好", "text: \(result.text)")
        context.check(result.caret == 2, "caret: \(result.caret)")
    }
}
