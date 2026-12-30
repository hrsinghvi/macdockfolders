import Foundation
import Testing

@testable import NestCore

@Test func acceptsOpenWithUUID() throws {
    let id = UUID()
    let url = try #require(URL(string: "nest://open?folder=\(id.uuidString)"))
    #expect(NestURL.folderID(from: url) == id)
}

@Test(arguments: [
    "nest://add?folder=00000000-0000-0000-0000-000000000001",
    "nest://open",
    "nest://open?folder=",
    "nest://open?folder=../x",
    "nest://open?folder=abc",
    "nest://open?id=00000000-0000-0000-0000-000000000001",
    "nest://open/?folder=00000000-0000-0000-0000-000000000001",
    "nest://open/x?folder=00000000-0000-0000-0000-000000000001",
    "nest://open?folder=00000000-0000-0000-0000-000000000001&path=/tmp",
    "nest://open?folder=00000000-0000-0000-0000-000000000001#x",
    "nest://me@open?folder=00000000-0000-0000-0000-000000000001",
    "nest://open:80?folder=00000000-0000-0000-0000-000000000001",
    "nest:open?folder=00000000-0000-0000-0000-000000000001",
    "http://open?folder=00000000-0000-0000-0000-000000000001",
])
func rejectsEverythingElse(string: String) throws {
    let url = try #require(URL(string: string))
    #expect(NestURL.folderID(from: url) == nil)
}
