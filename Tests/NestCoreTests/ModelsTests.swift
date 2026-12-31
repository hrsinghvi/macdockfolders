import Foundation
import Testing

@testable import NestCore

@Test func rejectsNonAppURL() {
    #expect(AppRef(url: URL(filePath: "/etc/hosts")) == nil)
    #expect(AppRef(url: URL(filePath: "/nope/Missing.app")) == nil)
}

@Test func resolvesInstalledAndMissingApps() throws {
    var app = try #require(AppRef(url: URL(filePath: "/System/Applications/Calculator.app")))
    #expect(app.resolvedURL() != nil)
    app.path = "/moved/Calculator.app"
    #expect(app.resolvedURL() != nil)
    app.bundleID = "dev.nest.does-not-exist"
    #expect(app.resolvedURL() == nil)
}

@Test func openAppsAreFoundByPathOrBundleID() throws {
    let app = try #require(AppRef(url: URL(filePath: "/System/Applications/Notes.app")))
    #expect(app.isOpen(in: ["/System/Applications/Notes.app"]))
    #expect(app.isOpen(in: ["/moved/Notes.app", "com.apple.Notes"]))
    #expect(!app.isOpen(in: ["/System/Applications/Mail.app", "com.apple.mail"]))
}
