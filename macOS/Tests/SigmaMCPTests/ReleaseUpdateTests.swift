import Foundation
import XCTest
@testable import CraftSigmaTab

final class ReleaseUpdateTests: XCTestCase {
    func testInstalledVersionUsesReleaseChannelAndFallsBackOnlyForMissingMetadata() {
        var info = ["CraftSigmaTabReleaseVersion": "1.0.0-beta.1", "CFBundleShortVersionString": "1.0.0"]
        XCTAssertEqual(ReleaseUpdate.installedVersion(in: info), "1.0.0-beta.1")
        for empty in ["", "  ", "\n"] {
            info["CraftSigmaTabReleaseVersion"] = empty
            XCTAssertEqual(ReleaseUpdate.installedVersion(in: info), "1.0.0")
        }
        info["CraftSigmaTabReleaseVersion"] = nil
        XCTAssertEqual(ReleaseUpdate.installedVersion(in: info), "1.0.0")
        XCTAssertNil(ReleaseUpdate.installedVersion(in: ["CFBundleShortVersionString": " "]))
        XCTAssertNil(ReleaseUpdate.installedVersion(in: [:]))
        XCTAssertNil(ReleaseUpdate.installedVersion(in: nil))
    }

    @MainActor
    func testUpdateCheckRejectsMissingVersionBeforeCatalogRequest() async {
        do {
            _ = try await ReleaseUpdate.check(installed: "")
            XCTFail("Expected a missing version error")
        } catch ReleaseUpdate.CheckError.invalidInstalledVersion {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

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

    func testTransitionsFromAlpha15ThroughBetaAndRCToStable() throws {
        let sequence = ["0.3.0-alpha.15", "1.0.0-beta.1", "1.0.0-beta.2", "1.0.0-beta.10", "1.0.0-rc.1", "1.0.0"]
        for (current, next) in zip(sequence, sequence.dropFirst()) {
            let feed = try data([release("v" + next, prerelease: next != "1.0.0"), release("v" + current)])
            let update = try XCTUnwrap(ReleaseUpdate.available(in: feed, installed: current))
            XCTAssertEqual(update.version, next)
            XCTAssertEqual(update.page.absoluteString, "https://github.com/asyakovenko/craft-sigmatab/releases/tag/v" + next)
            XCTAssertNil(try ReleaseUpdate.available(in: feed, installed: next))
        }
    }

    func testSelectsOnlyUploadedMacAssetsWithValidVersions() throws {
        let incompatible = [
            release("v1.0.0-beta.2", assetSuffix: "macos-x86_64.dmg"),
            release("v1.0.0-beta.3", assetState: "starter"),
            release("v1.0.0-beta.04"), release("v1.0.0-preview.1"),
            release("v1.0.0-rc"), release("v1.0.0-alpha.1.2"), release("v01.0.0")
        ]
        let installed = "0.3.0-alpha.15"
        XCTAssertThrowsError(try ReleaseUpdate.available(in: data(incompatible), installed: installed)) { error in
            guard case ReleaseUpdate.CheckError.noCompatibleRelease = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        for suffix in ["macos-arm64.dmg", "macOS-AppleSilicon.dmg"] {
            let feed = try data(incompatible + [release("v1.0.0-beta.1", assetSuffix: suffix)])
            XCTAssertEqual(try ReleaseUpdate.available(in: feed, installed: installed)?.version, "1.0.0-beta.1", suffix)
        }
    }

    private func release(
        _ tag: String,
        prerelease: Bool = true,
        draft: Bool = false,
        downloads: Bool = true,
        assetSuffix: String = "macos-arm64.dmg",
        assetState: String = "uploaded"
    ) -> [String: Any] {
        let normalized = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let version = normalized.split(separator: "+")[0]
        let asset = "Craft-SigmaTab-\(version)-\(assetSuffix)"
        return [
            "tag_name": tag, "prerelease": prerelease, "draft": draft,
            "html_url": "https://example.invalid/untrusted",
            "assets": [[
                "name": downloads ? asset : "source.zip",
                "state": assetState
            ]]
        ]
    }

    private func data(_ releases: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: releases)
    }
}
