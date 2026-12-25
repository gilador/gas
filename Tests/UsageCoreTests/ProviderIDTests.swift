import XCTest
@testable import UsageCore

final class ProviderIDTests: XCTestCase {
    func testDisplayOrderIsClaudeThenOpenAIThenXAIThenGemini() {
        XCTAssertEqual(ProviderID.displayOrder, [.claude, .openai, .xai, .gemini])
    }

    func testOnlyXAIAndGeminiAreOffByDefault() {
        XCTAssertTrue(ProviderID.claude.isEnabledByDefault)
        XCTAssertTrue(ProviderID.openai.isEnabledByDefault)
        XCTAssertFalse(ProviderID.xai.isEnabledByDefault)
        XCTAssertFalse(ProviderID.gemini.isEnabledByDefault)
    }

    func testDisplayNames() {
        XCTAssertEqual(ProviderID.claude.displayName, "Claude")
        XCTAssertEqual(ProviderID.openai.displayName, "OpenAI")
        XCTAssertEqual(ProviderID.xai.displayName, "xAI")
        XCTAssertEqual(ProviderID.gemini.displayName, "Gemini")
    }

    func testGlyphs() {
        XCTAssertEqual(ProviderID.claude.glyph, "◐")
        XCTAssertEqual(ProviderID.openai.glyph, "⬡")
        XCTAssertEqual(ProviderID.xai.glyph, "✕")
        XCTAssertEqual(ProviderID.gemini.glyph, "✦")
    }

    func testSignInHints() {
        XCTAssertEqual(ProviderID.claude.signInHint, "Run /login in Claude Code")
        XCTAssertEqual(ProviderID.openai.signInHint, "Run codex login in Terminal")
        XCTAssertEqual(ProviderID.xai.signInHint, "Run grok login in Terminal")
        XCTAssertEqual(ProviderID.gemini.signInHint, "Run agy login (or gemini) in Terminal")
    }

    func testClientNames() {
        XCTAssertEqual(ProviderID.claude.clientName, "Claude Code")
        XCTAssertEqual(ProviderID.openai.clientName, "Codex CLI")
        XCTAssertEqual(ProviderID.xai.clientName, "Grok CLI")
        XCTAssertEqual(ProviderID.gemini.clientName, "Antigravity CLI")
    }

    func testEveryCaseHasNonEmptyMetadata() {
        for id in ProviderID.allCases {
            XCTAssertFalse(id.displayName.isEmpty, "\(id)")
            XCTAssertFalse(id.glyph.isEmpty, "\(id)")
            XCTAssertFalse(id.clientName.isEmpty, "\(id)")
        }
    }
}
