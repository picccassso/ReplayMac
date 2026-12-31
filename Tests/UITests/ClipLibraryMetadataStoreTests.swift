import XCTest
@testable import UI

final class ClipLibraryMetadataStoreTests: XCTestCase {
    func testLoadMigratesLegacyReplayMacMetadataFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let legacyURL = directory.appendingPathComponent(".ReplayMacClipLibrary.json")
        let metadata = [
            "/tmp/clip.mp4": ClipUserMetadata(
                displayName: "Highlight",
                isFavorite: true,
                tags: ["game"],
                notes: "Legacy metadata"
            )
        ]
        try JSONEncoder().encode(metadata).write(to: legacyURL)

        XCTAssertEqual(ClipLibraryMetadataStore.load(in: directory), metadata)
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: directory.appendingPathComponent(".ReplayCapClipLibrary.json").path
            )
        )
    }

    func testUnreadableMetadataIsBackedUpBeforeItCanBeOverwritten() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let metadataURL = ClipLibraryMetadataStore.metadataURL(in: directory)
        let unreadable = Data("{\"/tmp/clip.mp4\": {\"displayName\": ".utf8)
        try unreadable.write(to: metadataURL)

        XCTAssertEqual(ClipLibraryMetadataStore.load(in: directory), [:])

        // The library saves right after loading; the original bytes must survive that.
        ClipLibraryMetadataStore.save([:], in: directory)
        let backupURL = ClipLibraryMetadataStore.unreadableBackupURL(for: metadataURL)
        XCTAssertEqual(try Data(contentsOf: backupURL), unreadable)
    }

    func testMissingMetadataFileLoadsEmptyWithoutBackup() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertEqual(ClipLibraryMetadataStore.load(in: directory), [:])
        let backupURL = ClipLibraryMetadataStore.unreadableBackupURL(
            for: ClipLibraryMetadataStore.metadataURL(in: directory)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))
    }

    func testLegacyMetadataWithoutGameFieldsDecodesCleanly() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let legacyJSON = """
        {
          "/tmp/legacy.mp4": {
            "displayName": "Old Clip",
            "isFavorite": true,
            "tags": ["clutch"],
            "notes": "Saved before game binding"
          }
        }
        """
        let metadataURL = ClipLibraryMetadataStore.metadataURL(in: directory)
        try Data(legacyJSON.utf8).write(to: metadataURL)

        let loaded = ClipLibraryMetadataStore.load(in: directory)
        XCTAssertEqual(
            loaded["/tmp/legacy.mp4"],
            ClipUserMetadata(
                displayName: "Old Clip",
                isFavorite: true,
                tags: ["clutch"],
                notes: "Saved before game binding",
                gameName: nil,
                gameBundleID: nil
            )
        )
        let backupURL = ClipLibraryMetadataStore.unreadableBackupURL(for: metadataURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))
    }

    func testGameMetadataRoundTripsThroughSaveAndLoad() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let metadata = [
            "/tmp/bg3.mp4": ClipUserMetadata(
                displayName: "Boss Fight",
                isFavorite: false,
                tags: ["rpg"],
                notes: "Honor mode",
                gameName: "Baldur's Gate 3",
                gameBundleID: "com.larian.bg3"
            ),
            "/tmp/gfn.mp4": ClipUserMetadata(
                gameName: "Cyberpunk 2077",
                gameBundleID: nil
            )
        ]

        ClipLibraryMetadataStore.save(metadata, in: directory)
        XCTAssertEqual(ClipLibraryMetadataStore.load(in: directory), metadata)
    }
}
