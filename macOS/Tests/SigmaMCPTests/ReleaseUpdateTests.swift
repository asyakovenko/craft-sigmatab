import Foundation
import XCTest
@testable import CraftSigmaTab

final class ReleaseUpdateTests: XCTestCase {
    func testSelectsNewestDownloadableMacReleaseWithoutTrustingFeedLinks() throws {
        let feed = try data([
            release("v0.3.0-alpha.9"),
            release("v0.3.0-alpha.10"),
            release("v0.3.0-alpha.12", draft: true),
            release("v0.3.0-alpha.13", downloads: false),
            release("mcp-package-v0.3.0-alpha.14")
        ])
        let update = try XCTUnwrap(ReleaseUpdate.available(in: feed, installed: "0.3.0-alpha.9"))
        XCTAssertEqual(update.version, "0.3.0-alpha.10")
        XCTAssertEqual(update.page.absoluteString, "https://github.com/asyakovenko/craft-sigmatab/releases/tag/v0.3.0-alpha.10")
    }

    func testStableReleaseDoesNotOfferBetaButNewStableSupersedesPrerelease() throws {
        let feed = try data([
            release("v1.1.0-beta.1"), release("v1.0.0", prerelease: false)
        ])
        XCTAssertNil(try ReleaseUpdate.available(in: feed, installed: "1.0.0"))
        XCTAssertEqual(try ReleaseUpdate.available(in: feed, installed: "1.0.0-rc.2")?.version, "1.1.0-beta.1")
        let sameSeries = try data([release("v1.0.0", prerelease: false), release("v1.0.0-rc.10")])
        XCTAssertEqual(try ReleaseUpdate.available(in: sameSeries, installed: "1.0.0-rc.2")?.version, "1.0.0")
    }

    func testOlderReleasesAndBuildMetadataDoNotTriggerDowngrade() throws {
        let feed = try data([release("v0.3.0-alpha.7+gitverse.1"), release("v0.3.0-alpha.8")])
        XCTAssertNil(try ReleaseUpdate.available(in: feed, installed: "0.3.0-alpha.9"))
        XCTAssertNil(try ReleaseUpdate.available(in: data([release("v0.3.0-alpha.7+gitverse.1")]), installed: "0.3.0-alpha.7"))
    }

    func testMissingCompatibleCatalogAndInvalidDataAreErrors() throws {
        let feed = try data([release("v1.0.0", prerelease: false, downloads: false), release("v1.1.0-beta.1")])
        XCTAssertThrowsError(try ReleaseUpdate.available(in: feed, installed: "1.0.0"))
        XCTAssertThrowsError(try ReleaseUpdate.available(in: Data("{}".utf8), installed: "1.0.0"))
        XCTAssertThrowsError(try ReleaseUpdate.available(in: feed, installed: "development"))
    }

    private func release(_ tag: String, prerelease: Bool = true, draft: Bool = false, downloads: Bool = true) -> [String: Any] {
        let asset = "Craft-SigmaTab-\(tag.dropFirst().split(separator: "+")[0])-macos-arm64.dmg"
        return [
            "tag_name": tag, "prerelease": prerelease, "draft": draft,
            "html_url": "https://example.invalid/untrusted",
            "assets": [["name": downloads ? asset : "source.zip", "state": "uploaded"]]
        ]
    }

    private func data(_ releases: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: releases)
    }
}
