import XCTest
@testable import Chalk

final class CardParseTests: XCTestCase {
    let md = """
    Intro line with a :: that isn't a card.

    ## Why normalize {toggle="true"}
    \t- Removes redundancy

    <details>
    <summary>Flashcards</summary>
    \t- What does 1NF require? :: Atomic values
    \t- What is a partial dependency? :: Depends on part of the key
    \t- What does 1NF require? :: Duplicate question
    </details>
    """

    func testOnlyCardsInsideTheFlashcardsSection() {
        let cards = CardParse.cards(lectureID: "a", md: md)
        XCTAssertEqual(cards.map(\.question), ["What does 1NF require?", "What is a partial dependency?"])
        XCTAssertEqual(cards[0].answer, "Atomic values")
    }

    func testIDFollowsTheQuestion() {
        XCTAssertEqual(ReviewCard.key("a", "Q?"), ReviewCard.key("a", "q?"))
        XCTAssertNotEqual(ReviewCard.key("a", "Q?"), ReviewCard.key("b", "Q?"))
    }

    func testEditKeepsIndentAndMarker() throws {
        let c = CardParse.cards(lectureID: "a", md: md)[1]
        let out = try XCTUnwrap(CardParse.replacing(c, in: md, with: ("New Q", "New A")))
        XCTAssertTrue(out.contains("\t- New Q :: New A"))
        XCTAssertFalse(out.contains("partial dependency"))
    }

    func testDeleteRemovesTheLine() throws {
        let c = CardParse.cards(lectureID: "a", md: md)[1]
        let out = try XCTUnwrap(CardParse.replacing(c, in: md, with: nil))
        XCTAssertEqual(CardParse.cards(lectureID: "a", md: out).count, 1)
    }
}
