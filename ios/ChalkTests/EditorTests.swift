import XCTest
@testable import Chalk

final class NotionMDTests: XCTestCase {
    let sample = """
    Short summary of the class with **bold**, *italic* and `code`.

    <callout icon="⚠️" color="yellow_bg">
    	**Exam:** know the difference between 2NF and 3NF.
    </callout>

    ## Normalization {toggle="true"}
    	- First normal form: atomic values
    		- no repeating groups
    	- Second normal form {color="red"}
    	<details>
    	<summary>Example</summary>
    		1. Student table
    		2. Course table
    	</details>

    # Plain heading

    - [ ] Review slides
    - [x] Read chapter 3

    > Sabi ni sir: "basahin niyo yung chapter 3"

    ```sql
    SELECT * FROM t;
    ```

    $$
    a^2 + b^2 = c^2
    $$

    ---

    <columns>
    	<column>
    		Left
    	</column>
    	<column>
    		Right
    	</column>
    </columns>

    Text with <span color="blue">blue words</span> and a [link](https://example.com).
    """

    func testParseStructure() {
        let b = NotionMD.parse(sample)
        XCTAssertEqual(b[0].kind, .text)
        XCTAssertEqual(b[1].kind, .callout)
        XCTAssertEqual(b[1].icon, "⚠️")
        XCTAssertEqual(b[1].color, "yellow_bg")
        XCTAssertEqual(b[1].children.count, 1)
        XCTAssertEqual(b[2].kind, .h2)
        XCTAssertTrue(b[2].toggle)
        XCTAssertEqual(b[2].children.count, 3)
        XCTAssertEqual(b[2].children[0].children.count, 1)
        XCTAssertEqual(b[2].children[1].color, "red")
        XCTAssertEqual(b[2].children[2].kind, .toggle)
        XCTAssertEqual(b[2].children[2].text, "Example")
        XCTAssertEqual(b[2].children[2].children.map(\.kind), [.numbered, .numbered])
        XCTAssertEqual(b[3].kind, .h1)
        XCTAssertFalse(b[3].toggle)
        XCTAssertEqual(b[4].kind, .todo)
        XCTAssertFalse(b[4].checked)
        XCTAssertTrue(b[5].checked)
        XCTAssertEqual(b[6].kind, .quote)
        XCTAssertEqual(b[7].kind, .code)
        XCTAssertEqual(b[7].language, "sql")
        XCTAssertEqual(b[7].text, "SELECT * FROM t;")
        XCTAssertEqual(b[8].kind, .equation)
        XCTAssertEqual(b[8].text, "a^2 + b^2 = c^2")
        XCTAssertEqual(b[9].kind, .divider)
        XCTAssertEqual(b[10].kind, .columns)
        XCTAssertEqual(b[10].children.count, 2)
        XCTAssertEqual(b[10].children[1].children[0].text, "Right")
        XCTAssertEqual(b[11].kind, .text)
    }

    func testRoundTripIsStable() {
        let once = NotionMD.serialize(NotionMD.parse(sample))
        let twice = NotionMD.serialize(NotionMD.parse(once))
        XCTAssertEqual(once, twice)
        XCTAssertEqual(strip(NotionMD.parse(once)), strip(NotionMD.parse(sample)))
    }

    func testRowsRoundTrip() {
        let blocks = NotionMD.parse(sample)
        let rows = EditorDocument.flatten(blocks)
        XCTAssertEqual(strip(EditorDocument.tree(rows)), strip(blocks))
    }

    func testUnknownLinesKept() {
        let md = "<weird thing>\nplain\n"
        XCTAssertEqual(NotionMD.serialize(NotionMD.parse(md)), "<weird thing>\n\nplain\n")
    }

    func testInlineRoundTrip() {
        for s in ["plain", "**bold** and *italic*", "~~gone~~ `x*y`", "<span color=\"red\">red **bold**</span> end",
                  "[link **b**](https://a.b)", "price \\$5 and 2\\*3", "$x^2$ inline", "<span underline=\"true\">u</span>"] {
            XCTAssertEqual(InlineMD.serialize(InlineMD.parse(s)), s, s)
        }
    }

    private func strip(_ b: [Block]) -> [String] {
        var out: [String] = []
        func walk(_ bs: [Block], _ d: Int) {
            for x in bs {
                out.append("\(d)|\(x.kind)|\(x.text)|\(x.checked)|\(x.toggle)|\(x.color ?? "")|\(x.icon ?? "")|\(x.language ?? "")")
                walk(x.children, d + 1)
            }
        }
        walk(b, 0)
        return out
    }
}

@MainActor
final class EditorDocumentTests: XCTestCase {
    func testSplitIndentFold() {
        let d = EditorDocument(markdown: "- one\n")
        let id = d.rows[0].id
        d.split(id, before: "one", after: "two")
        XCTAssertEqual(d.rows.map(\.kind), [.bullet, .bullet])
        d.indent(d.rows[1].id)
        XCTAssertEqual(d.rows[1].depth, 1)
        XCTAssertEqual(d.markdown, "- one\n\t- two\n")
        d.turn(id, into: .toggle)
        d.toggleCollapsed(id)
        XCTAssertEqual(d.visible.count, 1)
        d.undo(); d.undo(); d.undo()
        XCTAssertEqual(d.markdown, "- one\n")
    }

    func testShortcutsAndBackspace() {
        let d = EditorDocument(markdown: "")
        let id = d.rows[0].id
        XCTAssertTrue(d.shortcut(id, typed: "## "))
        XCTAssertEqual(d.rows[0].kind, .h2)
        d.backspaceAtStart(id)
        XCTAssertEqual(d.rows[0].kind, .text)
    }

    func testMoveKeepsChildren() {
        let d = EditorDocument(markdown: "- a\n\t- a1\n- b\n")
        d.move(d.rows[2].id, up: true)
        XCTAssertEqual(d.markdown, "- b\n- a\n\t- a1\n")
    }

    func testImageWidthRoundTrip() {
        let md = "![ER diagram|250](images/ab12.jpg)\n\n![](https://example.com/x.png)\n"
        let b = NotionMD.parse(md)
        XCTAssertEqual(b[0].kind, .image)
        XCTAssertEqual(b[0].text, "ER diagram")
        XCTAssertEqual(b[0].width, 250)
        XCTAssertEqual(b[0].url, "images/ab12.jpg")
        XCTAssertNil(b[1].width)
        XCTAssertEqual(NotionMD.serialize(b), md)
        let d = EditorDocument(markdown: md)
        d.setWidth(d.rows[0].id, 180)
        XCTAssertTrue(d.markdown.hasPrefix("![ER diagram|180](images/ab12.jpg)"))
        d.setWidth(d.rows[0].id, nil)
        XCTAssertTrue(d.markdown.hasPrefix("![ER diagram](images/ab12.jpg)"))
    }

    func testPlaceImage() {
        // an empty line becomes the image, with a line to keep writing under it
        let d = EditorDocument(markdown: "a\n\n")
        d.rows.append(Row(kind: .text))
        d.placeImage("images/x.jpg", at: d.rows.last!.id)
        XCTAssertEqual(d.rows.map(\.kind), [.text, .image, .text])
        XCTAssertEqual(d.selectedImage, d.rows[1].id)
        // below a line with text
        let e = EditorDocument(markdown: "a\n\nb\n")
        e.placeImage("images/y.jpg", at: e.rows[0].id)
        XCTAssertEqual(e.rows.map(\.kind), [.text, .image, .text])
        XCTAssertEqual(e.rows[2].text, "b")
        XCTAssertEqual(e.imageURL("images/y.jpg"), nil, "no folder set")
        e.baseDir = URL(filePath: "/tmp/c")
        XCTAssertEqual(e.imageURL("images/y.jpg")?.path(), "/tmp/c/images/y.jpg")
    }

    func testDropAboveBelowAndIntoToggle() {
        let md = "- a\n\t- a1\n- b\n\n<details>\n<summary>T</summary>\n\tinside\n</details>\n"
        // below a row goes after its children
        var d = EditorDocument(markdown: md)
        d.move(d.rows[2].id, to: d.rows[0].id, place: .after)
        XCTAssertEqual(d.rows.map(\.text).prefix(3), ["a", "a1", "b"])
        // above the first row
        d = EditorDocument(markdown: md)
        d.move(d.rows[2].id, to: d.rows[0].id, place: .before)
        XCTAssertEqual(d.rows.map(\.text).prefix(3), ["b", "a", "a1"])
        XCTAssertEqual(d.rows[0].depth, 0)
        // into a toggle: first child, toggle opens
        d = EditorDocument(markdown: md)
        let toggle = d.rows.first { $0.kind == .toggle }!.id
        XCTAssertTrue(d.rows[d.index(toggle)!].collapsed)
        d.move(d.rows[2].id, to: toggle, place: .inside)
        let i = d.index(toggle)!
        XCTAssertEqual(d.rows[i + 1].text, "b")
        XCTAssertEqual(d.rows[i + 1].depth, d.rows[i].depth + 1)
        XCTAssertFalse(d.rows[i].collapsed)
        // a block can't go inside itself
        d = EditorDocument(markdown: md)
        let before = d.markdown
        d.move(d.rows[0].id, to: d.rows[1].id, place: .inside)
        XCTAssertEqual(d.markdown, before)
    }
}

final class RealNotesTests: XCTestCase {
    func testNotesFromTheServerRoundTrip() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "real-notes", withExtension: "md"))
        let md = try String(contentsOf: url, encoding: .utf8)
        let blocks = NotionMD.parse(md)
        XCTAssertEqual(blocks.first?.kind, .text)
        XCTAssertTrue(blocks.contains { $0.kind == .callout })
        let topics = blocks.filter { $0.isHeading && $0.toggle }
        XCTAssertGreaterThanOrEqual(topics.count, 2)
        XCTAssertTrue(topics[0].children.contains { $0.kind == .toggle })
        XCTAssertFalse(blocks.contains { $0.kind == .text && $0.text.hasPrefix("<") }, "an HTML tag was left as text")
        let once = NotionMD.serialize(blocks)
        XCTAssertEqual(NotionMD.serialize(NotionMD.parse(once)), once)
    }
}

final class EditorFixTests: XCTestCase {
    func testTextThatLooksLikeABlockStaysText() {
        for t in ["1984. Orwell wrote it", "- not a list", "> not a quote", "# not a heading", "---", "\\*\\*\\*"] {
            let md = NotionMD.serialize([Block(kind: .text, text: t)])
            let back = NotionMD.parse(md)
            XCTAssertEqual(back.count, 1, t)
            XCTAssertEqual(back.first?.kind, .text, t)
            XCTAssertEqual(back.first?.text, t, t)
        }
    }

    func testStrayClosingTagDoesNotDropTheRest() {
        let b = NotionMD.parse("one\n</details>\ntwo\n")
        XCTAssertEqual(b.map(\.text), ["one", "two"])
    }

    func testNewlinesInARowStayInsideItsToggle() {
        var t = Block(kind: .toggle, text: "T")
        t.children = [Block(kind: .text, text: "a\nb")]
        let back = NotionMD.parse(NotionMD.serialize([t, Block(kind: .text, text: "after")]))
        XCTAssertEqual(back.count, 2)
        XCTAssertEqual(back[0].children.first?.text, "a b")
    }

    @MainActor
    func testPasteMakesRows() {
        let d = EditorDocument(markdown: "- x\n")
        d.paste(d.rows[0].id, before: "x", lines: ["1", "2", "3"], after: "!")
        XCTAssertEqual(d.markdown, "- x1\n- 2\n- 3!\n")
    }

    @MainActor
    func testUndoTyping() {
        let d = EditorDocument(markdown: "hello\n")
        d.setText(d.rows[0].id, "hello world")
        d.undo()
        XCTAssertEqual(d.markdown, "hello\n")
    }

    // notes from a real class: toggles inside list items under a toggle heading used to hang the parser
    func testToggleInsideListItemDoesNotHang() {
        let md = """
        ## What a critique is {toggle="true"}
        \t- A **critique** is a genre of academic writing.
        \t- <details>
        \t<summary>The two things you must do</summary>
        \t\t- First, a brief summary.
        \t\t- Second, your evaluation.
        \t</details>
        \t- <details>
        \t<summary>What can be critiqued</summary>
        \t\t- Novels, films, shows.
        \t</details>

        ## Criticizing {toggle="true"}
        \t- Judging someone or something.
        \t</details>
        \t</callout>
        After.
        """
        let blocks = NotionMD.parse(md)
        XCTAssertEqual(blocks.first?.children.count, 3)
        XCTAssertEqual(blocks.first?.children[1].kind, .toggle)
        XCTAssertEqual(blocks.first?.children[1].text, "The two things you must do")
        XCTAssertEqual(blocks.first?.children[1].children.count, 2)
        XCTAssertEqual(blocks.last?.text, "After.")
    }

    @MainActor func testFlashcardsFromSection() {
        let d = EditorDocument(markdown: """
        ## Flashcards {toggle="true"}
        \t- What does 1NF require? :: **Atomic** values
        \t- Not a card
        \t- Partial dependency? :: Depends on part of the key
        ## Other
        - Outside? :: not counted
        """)
        let h = d.rows.first { $0.text == "Flashcards" }!
        let cards = d.flashcards(under: h.id)
        XCTAssertEqual(cards.map(\.question), ["What does 1NF require?", "Partial dependency?"])
        XCTAssertEqual(cards.first?.answer, "**Atomic** values")
        XCTAssertTrue(d.flashcards(under: d.rows.first { $0.text == "Other" }!.id).isEmpty)
    }
}
