@testable import TMDB_Search
import XCTest

final class NearMissTests: XCTestCase {
    /// The reported case: TMDB 10775 is "Infernal Affairs", typed one letter off.
    func testOneTypoInAWordStillMatches() {
        XCTAssertTrue(NearMiss.matches("Infernal Affairs", query: "Internal Affairs"))
        XCTAssertTrue(NearMiss.matches("Infernal Affairs II", query: "Internal Affairs"), "extra title words are fine")
    }

    func testAWordThatIsReallyDifferentDoesNotMatch() {
        XCTAssertFalse(NearMiss.matches("Intimate Affairs", query: "Internal Affairs"))
        XCTAssertFalse(NearMiss.matches("Affairs of State", query: "Internal Affairs"), "every typed word has to match")
    }

    func testShortWordsGetFewerEdits() {
        XCTAssertEqual(NearMiss.allowedEdits(for: "up"), 0)
        XCTAssertEqual(NearMiss.allowedEdits(for: "dune"), 1)
        XCTAssertEqual(NearMiss.allowedEdits(for: "internal"), 2)
        XCTAssertFalse(NearMiss.matches("Us", query: "Up"))
        XCTAssertTrue(NearMiss.matches("External Affairs", query: "Internal Affairs"), "two edits in a long word")
    }

    func testCaseAccentsAndPunctuationAreIgnored() {
        XCTAssertTrue(NearMiss.matches("Amélie", query: "amelie"))
        XCTAssertTrue(NearMiss.matches("Spider-Man: No Way Home", query: "spider man"))
    }

    func testEditDistance() {
        XCTAssertEqual(NearMiss.editDistance("internal", "infernal"), 1)
        XCTAssertEqual(NearMiss.editDistance("kitten", "sitting"), 3)
        XCTAssertEqual(NearMiss.editDistance("", "abc"), 3)
        XCTAssertEqual(NearMiss.editDistance("same", "same"), 0)
    }
}
