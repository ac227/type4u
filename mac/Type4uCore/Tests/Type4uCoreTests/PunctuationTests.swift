import Type4uCore

func runPunctuationTests(_ t: TestContext) {
    t.run("half-width to full-width") {
        var p = ChinesePunctuation()
        let pairs: [(String, String)] = [
            (",", "，"), (".", "。"), ("?", "？"), ("!", "！"),
            (":", "："), (";", "；"), ("(", "（"), (")", "）"),
            ("<", "《"), (">", "》"), ("[", "【"), ("]", "】"),
            ("\\", "、"), ("~", "～"),
        ]
        for (input, expected) in pairs {
            t.check(p.map(input) == expected, "\(input) -> \(p.map(input) ?? "nil")")
        }
    }

    t.run("quotes alternate") {
        var p = ChinesePunctuation()
        t.check(p.map("'") == "‘")
        t.check(p.map("'") == "’")
        t.check(p.map("\"") == "“")
        t.check(p.map("\"") == "”")
        p.reset()
        t.check(p.map("'") == "‘")
        t.check(p.map("\"") == "“")
    }

    t.run("ASCII symbols pass through") {
        var p = ChinesePunctuation()
        for symbol in ["/", "@", "#", "$", "%", "&", "*", "+", "=", "_", "|", "`"] {
            t.check(p.map(symbol) == nil, "\(symbol) should stay ASCII")
        }
        t.check(p.map("a") == nil)
        t.check(p.map(" ") == nil)
        t.check(p.map("，") == nil)
    }
}
