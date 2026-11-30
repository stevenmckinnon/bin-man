import Foundation
import Testing
@testable import BinManCore

/// The chat's markdown: every block and inline type, and what half-finished text looks like
/// while it streams.
@Suite struct MarkdownTests {
    // MARK: Blocks

    @Test func paragraphsSplitOnBlankLinesAndKeepLineBreaks() {
        #expect(Markdown.parse("One line\nsame para\n\nNext") == [.paragraph("One line\nsame para"), .paragraph("Next")])
    }

    @Test func bulletedAndNumberedLists() {
        #expect(Markdown.parse("- a\n- b\n* c") == [.list(MarkdownList(ordered: false, items: [.init(text: "a"), .init(text: "b"), .init(text: "c")]))])
        #expect(Markdown.parse("3. three\n4. four") == [.list(MarkdownList(ordered: true, start: 3, items: [.init(text: "three"), .init(text: "four")]))])
    }

    @Test func listsNestOneLevelAndFlattenDeeper() {
        let md = "- top\n  - child\n    - grandchild\n- next"
        let child = MarkdownList(ordered: false, items: [.init(text: "child"), .init(text: "grandchild")])
        #expect(Markdown.parse(md) == [.list(MarkdownList(ordered: false, items: [.init(text: "top", children: child), .init(text: "next")]))])
    }

    @Test func aListInterruptsAParagraph() {
        #expect(Markdown.parse("Here's what:\n- crumbs\n- diaries") == [
            .paragraph("Here's what:"),
            .list(MarkdownList(ordered: false, items: [.init(text: "crumbs"), .init(text: "diaries")])),
        ])
    }

    @Test func looseListsAndContinuationLines() {
        let md = "1. first\n   carries on\n\n2. second\n\nAfter"
        #expect(Markdown.parse(md) == [
            .list(MarkdownList(ordered: true, items: [.init(text: "first\ncarries on"), .init(text: "second")])),
            .paragraph("After"),
        ])
    }

    @Test func fencedCodeWithLanguage() {
        #expect(Markdown.parse("```swift\nlet x = 1\n\nprint(x)\n```\nafter") == [
            .code(language: "swift", code: "let x = 1\n\nprint(x)", closed: true), .paragraph("after"),
        ])
        #expect(Markdown.parse("~~~\nplain\n~~~") == [.code(language: nil, code: "plain", closed: true)])
    }

    @Test func blockQuotesParseTheirInsides() {
        #expect(Markdown.parse("> quoted\n> - item") == [
            .quote([.paragraph("quoted"), .list(MarkdownList(ordered: false, items: [.init(text: "item")]))]),
        ])
    }

    @Test func rulesAndHeadings() {
        #expect(Markdown.parse("---\n***\n- - -") == [.rule, .rule, .rule])
        #expect(Markdown.parse("## Big one ##\n#nothash") == [.heading(level: 2, text: "Big one"), .paragraph("#nothash")])
    }

    @Test func tablesWithAlignment() {
        let md = "| Name | Size |\n|:-----|-----:|\n| Caches | 2 GB |\n| Logs |"
        #expect(Markdown.parse(md) == [.table(MarkdownTable(header: ["Name", "Size"], alignments: [.leading, .trailing],
                                                           rows: [["Caches", "2 GB"], ["Logs", ""]]))])
    }

    @Test func aPipeInProseIsNotATable() {
        #expect(Markdown.parse("this | that") == [.paragraph("this | that")])
    }

    // MARK: Inline

    @Test func boldItalicStrikeAndCode() {
        #expect(MarkdownInline.parse("a **b** *c* ~~d~~ `e`") == [
            InlineRun("a "), InlineRun("b", bold: true), InlineRun(" "), InlineRun("c", italic: true), InlineRun(" "),
            InlineRun("d", strike: true), InlineRun(" "), InlineRun("e", code: true),
        ])
        #expect(MarkdownInline.parse("***both***") == [InlineRun("both", bold: true, italic: true)])
        #expect(MarkdownInline.parse("**bold *and italic***") == [InlineRun("bold ", bold: true), InlineRun("and italic", bold: true, italic: true)])
    }

    @Test func underscoresInsideWordsStayPut() {
        #expect(MarkdownInline.parse("snake_case_name and _it_") == [InlineRun("snake_case_name and "), InlineRun("it", italic: true)])
    }

    @Test func lonelyStarsAreLiteral() {
        #expect(MarkdownInline.parse("2 * 3 = 6") == [InlineRun("2 * 3 = 6")])
        #expect(MarkdownInline.parse("**never closed") == [InlineRun("**never closed")])
    }

    @Test func codeSpansAreLiteralInside() {
        #expect(MarkdownInline.parse("`**not bold**`") == [InlineRun("**not bold**", code: true)])
        #expect(MarkdownInline.parse("``a ` b``") == [InlineRun("a ` b", code: true)])
    }

    @Test func onlyWebAndEmailLinksOpen() {
        for link in ["https://x.com/a", "HTTP://x.com", "mailto:a@b.c"] { #expect(InlineRun.openable(link) != nil, "\(link)") }
        for link in ["", "file:///Users/me/evil.app", "smb://host/share", "FILE:///x", "binman-reveal:/x", "shortcuts://run", "javascript:alert(1)",
                     "x-apple.systempreferences:x", "/Users/me", "evil.app", "https:", "http:///x"] {
            #expect(InlineRun.openable(link) == nil, "\(link)")
        }
        let run = MarkdownInline.parse("[look](file:///Applications/Evil.app)").first
        #expect(run?.text == "look" && run?.openableURL == nil)
        #expect(MarkdownInline.parse("[look](https://x.com)").first?.openableURL?.host == "x.com")
    }

    @Test func linksAndBareURLs() {
        #expect(MarkdownInline.parse("see [the **docs**](https://x.com/a) now") == [
            InlineRun("see "), InlineRun("the ", link: "https://x.com/a"), InlineRun("docs", bold: true, link: "https://x.com/a"), InlineRun(" now"),
        ])
        #expect(MarkdownInline.parse("go to https://claude.ai/install.sh.") == [
            InlineRun("go to "), InlineRun("https://claude.ai/install.sh", link: "https://claude.ai/install.sh"), InlineRun("."),
        ])
    }

    @Test func escapes() {
        #expect(MarkdownInline.parse(#"\*not italic\*"#) == [InlineRun("*not italic*")])
    }

    @Test func pathsInCodeAreRecognised() {
        #expect(InlineRun("~/Library/Caches", code: true).path == "~/Library/Caches")
        #expect(InlineRun("/Users/me/Downloads", code: true).path == "/Users/me/Downloads")
        #expect(InlineRun("npm ci", code: true).path == nil)
        #expect(InlineRun("~/Library", code: false).path == nil)
    }

    // MARK: Streaming

    /// Each row: text so far, what it must look like while streaming. None of these may show a
    /// marker that later turns into formatting.
    static let partialBlocks: [(String, [MarkdownBlock])] = [
        ("Right then", [.paragraph("Right then")]),
        ("Right then.\n", [.paragraph("Right then.")]),
        ("Right then.\n-", [.paragraph("Right then.")]),
        ("Right then.\n- ", [.paragraph("Right then.")]),
        ("Right then.\n- Cr", [.paragraph("Right then."), .list(MarkdownList(ordered: false, items: [.init(text: "Cr")]))]),
        ("- one\n2", [.list(MarkdownList(ordered: false, items: [.init(text: "one")]))]),
        ("1. one\n2.", [.list(MarkdownList(ordered: true, items: [.init(text: "one")]))]),
        ("1. one\n2. t", [.list(MarkdownList(ordered: true, items: [.init(text: "one"), .init(text: "t")]))]),
        ("Text\n#", [.paragraph("Text")]),
        ("Text\n## Hea", [.paragraph("Text"), .heading(level: 2, text: "Hea")]),
        ("Text\n`", [.paragraph("Text")]),
        ("Text\n``", [.paragraph("Text")]),
        ("Text\n```", [.paragraph("Text"), .code(language: nil, code: "", closed: false)]),
        ("```sh\nrm -rf", [.code(language: "sh", code: "rm -rf", closed: false)]),
        ("```sh\nls\n`", [.code(language: "sh", code: "ls\n`", closed: false)]),
        ("```sh\nls\n```", [.code(language: "sh", code: "ls", closed: true)]),
        ("Quote:\n>", [.paragraph("Quote:")]),
        ("> half a quo", [.quote([.paragraph("half a quo")])]),
        ("Rule\n\n--", [.paragraph("Rule")]),
        ("| Name | Size |", [.table(MarkdownTable(header: ["Name", "Size"], alignments: [.leading, .leading], rows: []))]),
        ("| Name | Size |\n|---", [.table(MarkdownTable(header: ["Name", "Size"], alignments: [.leading, .leading], rows: []))]),
        ("| Name | Size |\n|---|---|\n| Ca", [.table(MarkdownTable(header: ["Name", "Size"], alignments: [.leading, .leading], rows: [["Ca", ""]]))]),
    ]

    @Test(arguments: partialBlocks.indices)
    func partialBlocksNeverShowAHalfMarker(_ index: Int) {
        let (input, expected) = Self.partialBlocks[index]
        #expect(Markdown.parse(input, streaming: true) == expected, "input: \(input.debugDescription)")
    }

    static let partialInline: [(String, [InlineRun])] = [
        ("This is **bo", [InlineRun("This is "), InlineRun("bo", bold: true)]),
        ("This is **", [InlineRun("This is **")]),
        ("This is *it", [InlineRun("This is "), InlineRun("it", italic: true)]),
        ("run `npm c", [InlineRun("run "), InlineRun("npm c", code: true)]),
        ("run `", [InlineRun("run ")]),
        ("see [the do", [InlineRun("see [the do")]),
        ("see [the docs](https://x.c", [InlineRun("see "), InlineRun("the docs", link: "")]),
        ("**done** and *op", [InlineRun("done", bold: true), InlineRun(" and "), InlineRun("op", italic: true)]),
        ("2 * 3", [InlineRun("2 * 3")]),
        ("~~gon", [InlineRun("gon", strike: true)]),
    ]

    @Test(arguments: partialInline.indices)
    func partialInlineStylesOptimistically(_ index: Int) {
        let (input, expected) = Self.partialInline[index]
        #expect(MarkdownInline.parse(input, streaming: true) == expected, "input: \(input.debugDescription)")
    }

    /// Streaming one character at a time, the kind of each block never changes once it's shown
    /// (a paragraph never becomes a list, a list never becomes a code block…).
    @Test func blocksNeverChangeKindWhileStreaming() {
        let answer = """
        Right then, here's the lie of the land.

        - **Crumbs** (app caches): `~/Library/Caches`, 4.1 GB
        - Old diaries (logs), 300 MB
          - mostly crash reports

        1. Bin the crumbs.
        2. Check the porch pile.

        ```sh
        du -sh ~/Library/Caches
        ```

        > Safe as houses.

        | Bin | Size |
        |-----|-----:|
        | Caches | 4.1 GB |

        ---
        That's your lot.
        """
        func kind(_ b: MarkdownBlock) -> String {
            switch b {
            case .paragraph: "p"; case .heading: "h"; case .list: "l"; case .code: "c"
            case .quote: "q"; case .rule: "r"; case .table: "t"
            }
        }
        let chars = Array(answer)
        var previous: [String] = []
        for n in 1...chars.count {
            let kinds = Markdown.parse(String(chars[0..<n]), streaming: true).map(kind)
            // Everything but the last block is settled and must match what was there before.
            let settled = Array(previous.dropLast())
            #expect(Array(kinds.prefix(settled.count)) == settled, "after \(n) chars: \(String(chars[0..<n]).suffix(30).debugDescription)")
            if let last = previous.last, kinds.count == previous.count {
                #expect(kinds.last == last, "last block changed kind after \(n) chars: \(String(chars[0..<n]).suffix(30).debugDescription)")
            }
            previous = kinds
        }
        #expect(previous == ["p", "l", "l", "c", "q", "t", "r", "p"])
    }
}
