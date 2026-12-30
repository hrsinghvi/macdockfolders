import Foundation
import Testing

@testable import NestCore

@Test func comparesVersionsByNumber() {
    #expect(UpdateCheck.isNewer("v1.10.0", than: "1.9.0"))
    #expect(!UpdateCheck.isNewer("v1.9.0", than: "1.10.0"))
}

@Test func sameVersionIsNotNewer() {
    #expect(!UpdateCheck.isNewer("v1.2.0", than: "1.2.0"))
    #expect(!UpdateCheck.isNewer("v1.2", than: "1.2.0"))
}

@Test(arguments: ["", "v", "latest", "v2.x", "2..0", "-2.0"])
func garbageTagIsNotNewer(tag: String) {
    #expect(!UpdateCheck.isNewer(tag, than: "1.0.0"))
}

private func body(_ page: String) -> Data {
    Data(#"{"tag_name": "v2.0.0", "html_url": "\#(page)"}"#.utf8)
}

@Test func readsReleaseWithGitHubPage() throws {
    let page = "https://github.com/hrsinghvi/macdockfolders/releases/tag/v2.0.0"
    let release = try UpdateCheck.release(from: body(page), status: 200)
    #expect(release.tag == "v2.0.0")
    #expect(release.page.absoluteString == page)
}

@Test(arguments: [
    "http://github.com/x", "https://evil.com/x", "https://github.com.evil.com/x",
    "https://github.com@evil.com/x", "file:///Applications",
])
func rejectsOtherPages(page: String) {
    #expect(throws: UpdateCheck.Failure.badResponse) {
        try UpdateCheck.release(from: body(page), status: 200)
    }
}

@Test func missingReleaseAndServerErrorDiffer() {
    #expect(throws: UpdateCheck.Failure.noRelease) {
        try UpdateCheck.release(from: Data(), status: 404)
    }
    #expect(throws: UpdateCheck.Failure.badResponse) {
        try UpdateCheck.release(from: Data(), status: 500)
    }
}
