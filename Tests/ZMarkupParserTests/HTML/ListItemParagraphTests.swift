//
//  ListItemParagraphTests.swift
//
//
//  Regression tests for issue #94: block elements (`<p>`, `<div>`, `<h1>`, ...), `<br>` and
//  nested lists inside `<li>` must keep the content on the bullet line and align every
//  following paragraph with the list item's text instead of the left margin.
//

import Foundation
@testable import ZMarkupParser
import XCTest
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

final class ListItemParagraphTests: XCTestCase {

    private let parser = ZHTMLParserBuilder.initWithDefault().build()

    private struct Paragraph {
        let text: String
        let style: NSParagraphStyle?

        var firstLineHeadIndent: CGFloat { style?.firstLineHeadIndent ?? 0 }
        var headIndent: CGFloat { style?.headIndent ?? 0 }
        /// Text with the leading `\t<marker>\t` of a bullet line removed.
        var content: String {
            guard text.hasPrefix("\t") else { return text }
            let parts = text.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            return parts.count == 3 ? String(parts[2]) : text
        }
        var isBulletLine: Bool { text.hasPrefix("\t") }
    }

    /// Splits the result into paragraphs the way TextKit lays them out: each paragraph uses the
    /// paragraph style of its first character.
    private func paragraphs(_ attributedString: NSAttributedString) -> [Paragraph] {
        let nsString = attributedString.string as NSString
        var result: [Paragraph] = []
        var location = 0
        while location < nsString.length {
            let range = nsString.paragraphRange(for: NSRange(location: location, length: 0))
            let text = nsString.substring(with: range).trimmingCharacters(in: .newlines)
            let style = attributedString.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            result.append(Paragraph(text: text, style: style))
            location = NSMaxRange(range)
        }
        return result
    }

    private func assertBulletLine(_ paragraph: Paragraph, content: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(paragraph.isBulletLine, "expected a bullet line, got \(paragraph.text.debugDescription)", file: file, line: line)
        XCTAssertEqual(paragraph.content, content, file: file, line: line)
        XCTAssertEqual(paragraph.firstLineHeadIndent, 0, "bullet lines rely on tab stops and must not be first-line indented", file: file, line: line)
    }

    private func assertContinuation(_ paragraph: Paragraph, text: String, alignedWith bulletLine: Paragraph, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(paragraph.isBulletLine, file: file, line: line)
        XCTAssertEqual(paragraph.text, text, file: file, line: line)
        XCTAssertGreaterThan(paragraph.headIndent, 0, file: file, line: line)
        XCTAssertEqual(paragraph.headIndent, bulletLine.headIndent, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(paragraph.firstLineHeadIndent, paragraph.headIndent, accuracy: 0.001, "continuation paragraph must start at the list item's content column", file: file, line: line)
    }

    // MARK: - Issue #94 reproduction

    func testIssue94Reproduction() {
        let html = """
        <ul>
          <li>Without p.</li>
          <li><p>With p.</p></li>
          <li>Without p.<p>Second sentence with p.</p></li>
        </ul>
        """
        let result = paragraphs(parser.render(html))
        XCTAssertEqual(result.count, 4, "\(result.map(\.text))")
        guard result.count == 4 else { return }

        assertBulletLine(result[0], content: "Without p.")
        // 2. The bullet and "With p." share the same line.
        assertBulletLine(result[1], content: "With p.")
        // 3. "Second sentence with p." aligns with "Without p.".
        assertBulletLine(result[2], content: "Without p.")
        assertContinuation(result[3], text: "Second sentence with p.", alignedWith: result[2])
    }

    func testParagraphOnlyListItemKeepsBulletOnSameLine() {
        let rendered = parser.render("<ul><li><p>With p.</p></li></ul>")
        let result = paragraphs(rendered)
        XCTAssertEqual(result.count, 1)
        assertBulletLine(result[0], content: "With p.")
        XCTAssertFalse(rendered.string.contains("\t\n"), "bullet must not be followed by a line break")
    }

    func testMultipleParagraphsInListItem() {
        let result = paragraphs(parser.render("<ul><li><p>First</p><p>Second</p><p>Third</p></li><li>Next</li></ul>"))
        XCTAssertEqual(result.map(\.content), ["First", "Second", "Third", "Next"])
        guard result.count == 4 else { return }
        assertBulletLine(result[0], content: "First")
        assertContinuation(result[1], text: "Second", alignedWith: result[0])
        assertContinuation(result[2], text: "Third", alignedWith: result[0])
        assertBulletLine(result[3], content: "Next")
    }

    func testOrderedListWithParagraphsKeepsNumbering() {
        let result = paragraphs(parser.render("<ol><li><p>A</p><p>A2</p></li><li><p>B</p></li><li>C</li></ol>"))
        XCTAssertEqual(result.map(\.text), ["\t1.\tA", "A2", "\t2.\tB", "\t3.\tC"])
        guard result.count == 4 else { return }
        assertContinuation(result[1], text: "A2", alignedWith: result[0])
    }

    func testOrderedListWithStartingItemNumberAndParagraphs() {
        let parser = ZHTMLParserBuilder.initWithDefault().add(OL_HTMLTagName(startingItemNumber: 5), withCustomStyle: MarkupStyle(paragraphStyle: .init(textListStyleType: .decimal))).build()
        let result = paragraphs(parser.render("<ol><li><p>A</p></li><li><p>B</p></li></ol>"))
        XCTAssertEqual(result.map(\.text), ["\t5.\tA", "\t6.\tB"])
    }

    // MARK: - Other block-level / breakline content inside a list item

    func testBreakLineInListItemAlignsWithContent() {
        let result = paragraphs(parser.render("<ul><li>A<br>B</li></ul>"))
        XCTAssertEqual(result.count, 2)
        guard result.count == 2 else { return }
        assertBulletLine(result[0], content: "A")
        assertContinuation(result[1], text: "B", alignedWith: result[0])
    }

    func testLeadingBreakLineInListItemIsPreserved() {
        // An explicit <br> is intentional, so the empty bullet line is kept.
        let result = paragraphs(parser.render("<ul><li><br>A</li></ul>"))
        XCTAssertEqual(result.count, 2)
        guard result.count == 2 else { return }
        assertBulletLine(result[0], content: "")
        assertContinuation(result[1], text: "A", alignedWith: result[0])
    }

    func testEmptyParagraphBeforeTextInListItem() {
        let result = paragraphs(parser.render("<ul><li><p></p>A</li></ul>"))
        XCTAssertEqual(result.count, 1)
        assertBulletLine(result[0], content: "A")
    }

    func testNestedBlocksAtStartOfListItem() {
        let result = paragraphs(parser.render("<ul><li><div><p>A</p></div>B</li></ul>"))
        XCTAssertEqual(result.count, 2)
        guard result.count == 2 else { return }
        assertBulletLine(result[0], content: "A")
        assertContinuation(result[1], text: "B", alignedWith: result[0])
    }

    func testHeadingInListItem() {
        let result = paragraphs(parser.render("<ul><li><h3>Title</h3>Body</li></ul>"))
        XCTAssertEqual(result.count, 2)
        guard result.count == 2 else { return }
        assertBulletLine(result[0], content: "Title")
        assertContinuation(result[1], text: "Body", alignedWith: result[0])
    }

    func testWhitespaceAroundParagraphInListItem() {
        let result = paragraphs(parser.render("<ul>\n  <li>\n    <p>A</p>\n  </li>\n</ul>"))
        XCTAssertEqual(result.first?.content, "A")
        XCTAssertEqual(result.first?.isBulletLine, true)
    }

    func testBlockQuoteInListItemKeepsItsOwnIndent() {
        // The blockquote style defines its own indent; it must stay consistent (first line == head).
        let result = paragraphs(parser.render("<ul><li>A<blockquote>Q</blockquote></li></ul>"))
        XCTAssertEqual(result.count, 2)
        guard result.count == 2 else { return }
        assertBulletLine(result[0], content: "A")
        XCTAssertEqual(result[1].text, "Q")
        XCTAssertEqual(result[1].firstLineHeadIndent, result[1].headIndent, accuracy: 0.001)
    }

    func testExplicitFirstLineHeadIndentIsRespected() {
        let parser = ZHTMLParserBuilder.initWithDefault()
            .set(P_HTMLTagName(), withCustomStyle: MarkupStyle(paragraphStyle: .init(firstLineHeadIndent: 30)))
            .build()
        let result = paragraphs(parser.render("<ul><li>A<p>B</p></li></ul>"))
        XCTAssertEqual(result.count, 2)
        guard result.count == 2 else { return }
        XCTAssertEqual(result[1].text, "B")
        XCTAssertEqual(result[1].firstLineHeadIndent, 30, accuracy: 0.001)
    }

    func testCustomListIndentIsUsedForContinuation() {
        let parser = ZHTMLParserBuilder.initWithDefault()
            .set(UL_HTMLTagName(), withCustomStyle: MarkupStyle(paragraphStyle: .init(textListHeadIndent: 20, textListIndent: 30)))
            .build()
        let result = paragraphs(parser.render("<ul><li>A<p>B</p></li></ul>"))
        XCTAssertEqual(result.count, 2)
        guard result.count == 2 else { return }
        assertBulletLine(result[0], content: "A")
        assertContinuation(result[1], text: "B", alignedWith: result[0])
        XCTAssertGreaterThan(result[1].firstLineHeadIndent, 50)
    }

    // MARK: - Nested lists

    func testTextAfterNestedListAlignsWithParentItem() {
        let result = paragraphs(parser.render("<ul><li>Parent<ul><li>Child</li></ul>More</li></ul>"))
        XCTAssertEqual(result.count, 3)
        guard result.count == 3 else { return }
        assertBulletLine(result[0], content: "Parent")
        assertBulletLine(result[1], content: "Child")
        XCTAssertGreaterThan(result[1].headIndent, result[0].headIndent)
        assertContinuation(result[2], text: "More", alignedWith: result[0])
    }

    func testThreeLevelNestedContinuationsAlignWithTheirOwnLevel() {
        let html = "<ul><li>L1<ul><li>L2<ul><li>L3<br>L3b</li></ul>L2b</li></ul>L1b</li></ul>"
        let result = paragraphs(parser.render(html))
        XCTAssertEqual(result.map(\.content), ["L1", "L2", "L3", "L3b", "L2b", "L1b"])
        guard result.count == 6 else { return }
        assertContinuation(result[3], text: "L3b", alignedWith: result[2])
        assertContinuation(result[4], text: "L2b", alignedWith: result[1])
        assertContinuation(result[5], text: "L1b", alignedWith: result[0])
        XCTAssertLessThan(result[0].headIndent, result[1].headIndent)
        XCTAssertLessThan(result[1].headIndent, result[2].headIndent)
    }

    func testNestedListWithParagraphsInEveryLevel() {
        let html = "<ol><li><p>A</p><ul><li><p>B</p><p>B2</p></li></ul><p>A2</p></li></ol>"
        let result = paragraphs(parser.render(html))
        XCTAssertEqual(result.map(\.content), ["A", "B", "B2", "A2"])
        guard result.count == 4 else { return }
        assertBulletLine(result[0], content: "A")
        assertBulletLine(result[1], content: "B")
        assertContinuation(result[2], text: "B2", alignedWith: result[1])
        assertContinuation(result[3], text: "A2", alignedWith: result[0])
    }

    func testNestedListAsFirstChildKeepsExistingLayout() {
        // Nested bullets are tab-aligned and cannot share the outer bullet line, so the
        // outer bullet stays on its own line (unchanged behaviour).
        let result = paragraphs(parser.render("<ul><li><ul><li>Child</li></ul></li></ul>"))
        XCTAssertEqual(result.count, 2)
        guard result.count == 2 else { return }
        assertBulletLine(result[0], content: "")
        assertBulletLine(result[1], content: "Child")
    }

    func testNestedListInsideParagraphAtStartOfListItem() {
        let result = paragraphs(parser.render("<ul><li><div><ul><li>Child</li></ul></div></li></ul>"))
        XCTAssertEqual(result.map(\.content), ["", "Child"])
    }

    // MARK: - No side effects

    func testParagraphsOutsideListsAreUnaffected() {
        let rendered = parser.render("Before<ul><li><p>A</p><p>B</p></li></ul><p>After</p>Tail<br>Line")
        let result = paragraphs(rendered)
        XCTAssertEqual(result.map(\.content), ["Before", "A", "B", "After", "Tail", "Line"])
        guard result.count == 6 else { return }
        assertBulletLine(result[1], content: "A")
        assertContinuation(result[2], text: "B", alignedWith: result[1])
        for paragraph in [result[0], result[3], result[4], result[5]] {
            XCTAssertEqual(paragraph.firstLineHeadIndent, 0, "\(paragraph.text) is outside the list and must not be indented")
            XCTAssertEqual(paragraph.headIndent, 0)
        }
    }

    func testPlainListsRenderUnchanged() {
        XCTAssertEqual(parser.render("<ol><li>A</li><li>B</li></ol>").string, "\t1.\tA\n\t2.\tB\n")
        let ul = paragraphs(parser.render("<ul><li>A</li><li>B<ul><li>C</li></ul></li></ul>"))
        XCTAssertEqual(ul.map(\.content), ["A", "B", "C"])
        XCTAssertTrue(ul.allSatisfy { $0.isBulletLine && $0.firstLineHeadIndent == 0 })
    }

    func testInternalAttributesDoNotLeak() {
        let keys: (NSAttributedString) -> Set<String> = { attributedString in
            var keys = Set<String>()
            attributedString.enumerateAttributes(in: NSRange(location: 0, length: attributedString.length)) { attributes, _, _ in
                keys.formUnion(attributes.keys.map(\.rawValue))
            }
            return keys
        }
        let html = "<ul><li><p>A</p>B<ul><li>C</li></ul></li></ul>"
        XCTAssertFalse(keys(parser.render(html)).contains { $0.hasPrefix("ZMarkupParser.") })

        let selector = parser.selector(html)
        if let ul = selector.first(.ul) {
            XCTAssertFalse(keys(parser.render(ul)).contains { $0.hasPrefix("ZMarkupParser.") })
        } else {
            XCTFail("selector should find <ul>")
        }
    }

    func testSelectorRenderMatchesFullRender() {
        let html = "<ul><li>Without p.<p>Second sentence with p.</p></li></ul>"
        let full = paragraphs(parser.render(html))
        let selected = paragraphs(parser.render(parser.selector(html)))
        XCTAssertEqual(full.map(\.text), selected.map(\.text))
        XCTAssertEqual(full.map(\.firstLineHeadIndent), selected.map(\.firstLineHeadIndent))
    }

    func testImageAsContinuationParagraphGetsListIndent() {
        let result = parser.render("<ul><li>A<br><img src=\"https://example.com/a.png\"/></li></ul>")
        let nsString = result.string as NSString
        let imageLocation = (0..<nsString.length).first { result.attribute(.attachment, at: $0, effectiveRange: nil) != nil }
        XCTAssertNotNil(imageLocation)
        if let imageLocation = imageLocation {
            let style = result.attribute(.paragraphStyle, at: imageLocation, effectiveRange: nil) as? NSParagraphStyle
            XCTAssertNotNil(style)
            XCTAssertGreaterThan(style?.firstLineHeadIndent ?? 0, 0)
        }
    }

    func testDeeplyNestedListsWithParagraphsRenderInLinearTime() {
        // Same shape as the issue #89 guard, but every item wraps its text in <p> and has a
        // trailing paragraph after the nested list, exercising the new continuation pass.
        let leaf = "<li><p>nested item content</p><p>second paragraph</p></li>"
        let inner = String(repeating: leaf, count: 7)
        var html = "<ol>" + inner + "<li><p>tail</p></li></ol>"
        for _ in 0..<11 {
            html = "<ol>" + inner + "<li><p>tail item</p>" + html + "<p>after nested</p></li></ol>"
        }

        let start = Date()
        let rendered = parser.render(html)
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertLessThan(elapsed, 2.0, "nested lists with paragraphs must stay fast (took \(elapsed)s)")
        let result = paragraphs(rendered)
        XCTAssertFalse(result.contains { $0.isBulletLine && $0.content.isEmpty }, "no bullet should be pushed onto its own line")
        for paragraph in result where !paragraph.isBulletLine {
            XCTAssertEqual(paragraph.firstLineHeadIndent, paragraph.headIndent, accuracy: 0.001, "\(paragraph.text) must align with its list item")
        }
    }
}
