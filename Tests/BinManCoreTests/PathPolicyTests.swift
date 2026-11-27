import Foundation
import Testing
@testable import BinManCore

@Suite struct PathPolicyTests {
    let home: TempDir
    let outside: TempDir
    let policy: PathPolicy

    init() throws {
        home = try TempDir()
        outside = try TempDir()
        policy = PathPolicy(home: home.url)
        try home.file("Library/Caches/com.example/blob")
        try home.file("Downloads/thing.zip")
        try home.file(".ssh/id_ed25519")
        try home.file("Library/Keychains/login.keychain-db")
        try home.file("Library/Mobile Documents/com~apple~CloudDocs/doc.txt")
        try home.file("Library/Application Support/BinMan/kerb.json")
        try home.file("Library/Application Support/Google/Chrome/Default/Login Data")
        try home.file("Pictures/Photos Library.photoslibrary/database/Photos.sqlite")
        try home.file("Library/Containers/com.example.app/Data/Library/Caches/x")
        try home.file("Library/Containers/com.example.app/Data/Documents/novel.txt")
        try home.file("Library/Group Containers/group.example/stuff")
        try outside.file("victim.txt")
    }

    @Test func allowsOrdinaryThingsInsideHome() {
        #expect(policy.mayList(home.path("Library/Caches")).isAllowed)
        #expect(policy.mayBin(home.path("Library/Caches/com.example")).isAllowed)
        #expect(policy.mayBin(home.path("Library/Caches/com.example/blob")).isAllowed)
        #expect(policy.mayBin(home.path("Downloads/thing.zip")).isAllowed)
        #expect(policy.mayBin(home.path("Library/Containers/com.example.app/Data/Library/Caches/x")).isAllowed)
    }

    @Test func allowedVerdictCarriesTheResolvedPath() {
        let verdict = policy.mayBin(home.path("Downloads/../Downloads/thing.zip"))
        #expect(verdict.resolvedURL?.path == home.path("Downloads/thing.zip").path)
    }

    @Test func homeAndTopLevelFoldersMayBeListedButNeverBinned() {
        #expect(policy.mayList(home.url).isAllowed)
        #expect(!policy.mayBin(home.url).isAllowed)
        #expect(policy.mayList(home.path("Downloads")).isAllowed)
        #expect(!policy.mayBin(home.path("Downloads")).isAllowed)
        #expect(!policy.mayBin(home.path("Library")).isAllowed)
        #expect(!policy.mayBin(home.path("Library/Caches")).isAllowed)
        #expect(!policy.mayBin(home.path("library/caches")).isAllowed)
    }

    @Test func outsideHomeIsDenied() {
        #expect(!policy.mayList(outside.path("victim.txt")).isAllowed)
        #expect(!policy.mayBin(outside.path("victim.txt")).isAllowed)
        #expect(!policy.mayList(URL(fileURLWithPath: "/etc")).isAllowed)
        #expect(!policy.mayBin(URL(fileURLWithPath: "/")).isAllowed)
    }

    @Test func sensitivePlacesAreDeniedForListingAndBinning() {
        let denied = [
            ".ssh", ".ssh/id_ed25519", ".SSH/id_ed25519",
            "Library/Keychains/login.keychain-db",
            "Library/Mobile Documents/com~apple~CloudDocs/doc.txt",
            "Library/Application Support/BinMan/kerb.json",
            "Library/Application Support/Google/Chrome/Default/Login Data",
            "Pictures/Photos Library.photoslibrary",
            "Pictures/Photos Library.photoslibrary/database/Photos.sqlite",
        ]
        for path in denied {
            #expect(!policy.mayList(home.path(path)).isAllowed, "\(path) should not be listable")
            #expect(policy.mayBin(home.path(path)).reason != nil, "\(path) should not be binnable")
        }
    }

    @Test func appContainersOnlyOfferTheirCaches() {
        #expect(!policy.mayBin(home.path("Library/Containers/com.example.app/Data/Documents/novel.txt")).isAllowed)
        #expect(!policy.mayBin(home.path("Library/Containers/com.example.app")).isAllowed)
        #expect(!policy.mayBin(home.path("Library/Group Containers/group.example/stuff")).isAllowed)
        #expect(policy.mayList(home.path("Library/Group Containers/group.example")).isAllowed)
    }

    @Test func symlinksAreJudgedByWhereTheyLead() throws {
        try home.link("Downloads/escape", to: outside.path("victim.txt"))
        try home.link("Downloads/keys", to: home.path(".ssh"))
        try home.link("Downloads/escape-dir", to: outside.url)
        #expect(!policy.mayBin(home.path("Downloads/escape")).isAllowed)
        #expect(!policy.mayBin(home.path("Downloads/keys/id_ed25519")).isAllowed)
        #expect(!policy.mayList(home.path("Downloads/keys")).isAllowed)
        #expect(!policy.mayBin(home.path("Downloads/escape-dir/victim.txt")).isAllowed)
    }

    @Test func dotDotCannotClimbOut() {
        let relativeToOutside = "Downloads/../../\(outside.url.lastPathComponent)/victim.txt"
        #expect(!policy.mayBin(home.path(relativeToOutside)).isAllowed)
        #expect(!policy.mayBin(home.path("Downloads/../.ssh/id_ed25519")).isAllowed)
        #expect(!policy.mayBin(home.path("Library/Caches/..")).isAllowed)
    }

    @Test func missingPathsAreDenied() {
        #expect(!policy.mayList(home.path("nope")).isAllowed)
        #expect(!policy.mayBin(home.path("Downloads/nope.zip")).isAllowed)
    }

    @Test func homeGivenThroughASymlinkStillWorks() throws {
        let links = try TempDir()
        try links.link("home", to: home.url)
        let viaLink = PathPolicy(home: links.path("home"))
        #expect(viaLink.home.path == home.url.path)
        #expect(viaLink.mayBin(home.path("Downloads/thing.zip")).isAllowed)
    }
}
