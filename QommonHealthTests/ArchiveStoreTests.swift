import XCTest
@testable import QommonHealth

final class ArchiveStoreTests: XCTestCase {
    private var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    @MainActor
    func testArchiveRoundTripAndVisitDateOrdering() async throws {
        let location = directory
        defer { try? FileManager.default.removeItem(at: location) }
        let store = ArchiveStore(directory: location)
        XCTAssertNil(store.loadError)
        XCTAssertNil(store.profile)
        let profile = ArchiveProfile(name: "林安", birthDate: Date(timeIntervalSince1970: 0), sex: .unspecified)
        try store.saveProfile(profile)
        let older = HealthRecord(title: "初诊", date: Date(timeIntervalSince1970: 100), department: .cardiology)
        let attachment = ArchiveAttachment(originalName: "报告.pdf", storedName: "original.pdf", text: "报告全文", pageCount: 2)
        let recent = HealthRecord(title: "复查", date: Date(timeIntervalSince1970: 200), department: .physicalExam,
                                  notes: "已归档", attachments: [attachment])
        let attachmentURL = try ArchivePaths.fileURL(for: attachment.storedName, in: location)
        try Data("original".utf8).write(to: attachmentURL)
        try store.saveRecord(recent)
        try store.saveRecord(older)

        let reopened = ArchiveStore(directory: location)
        XCTAssertNil(reopened.loadError)
        XCTAssertEqual(reopened.profile, profile)
        XCTAssertEqual(reopened.records, [recent, older])
        XCTAssertEqual(try Data(contentsOf: attachmentURL), Data("original".utf8))
    }

    @MainActor
    func testEditingAndRemovingAttachmentsKeepsSharedOriginalUntilLastReference() async throws {
        let location = directory
        defer { try? FileManager.default.removeItem(at: location) }
        let store = ArchiveStore(directory: location)
        try store.saveProfile(ArchiveProfile(name: "林安", birthDate: .distantPast, sex: .other))
        let attachment = ArchiveAttachment(originalName: "记录.txt", storedName: "source.txt", text: "原文")
        let original = try ArchivePaths.fileURL(for: attachment.storedName, in: location)
        try Data("sample".utf8).write(to: original)
        var first = HealthRecord(title: "档案 A", date: Date(), department: .surgery, attachments: [attachment])
        let second = HealthRecord(title: "档案 B", date: Date(), department: .surgery, attachments: [attachment])
        try store.saveRecord(first)
        try store.saveRecord(second)

        first.title = "复诊记录"
        first.department = .generalMedicine
        first.attachments[0].text = "更正后的识别文本"
        try store.saveRecord(first)
        let reopened = ArchiveStore(directory: location)
        XCTAssertEqual(reopened.records.count, 2)
        XCTAssertEqual(reopened.records.first { $0.id == first.id }, first)

        first.attachments = []
        try reopened.saveRecord(first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        try reopened.deleteRecord(id: second.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertEqual(ArchiveStore(directory: location).records, [first])
    }

    @MainActor
    func testUnreadableSnapshotIsPreservedOnSaveAndCanBeReloaded() async throws {
        let location = directory
        defer { try? FileManager.default.removeItem(at: location) }
        let store = ArchiveStore(directory: location)
        let profile = ArchiveProfile(name: "林安", birthDate: .distantPast, sex: .unspecified)
        try store.saveProfile(profile)
        let url = location.appendingPathComponent("archive.json")
        let valid = try Data(contentsOf: url)
        let damaged = Data("[malformed".utf8)
        try damaged.write(to: url)

        let reopened = ArchiveStore(directory: location)
        XCTAssertNotNil(reopened.loadError)
        XCTAssertThrowsError(try reopened.saveProfile(profile))
        XCTAssertEqual(try Data(contentsOf: url), damaged)
        try valid.write(to: url)
        reopened.reload()
        XCTAssertNil(reopened.loadError)
        XCTAssertEqual(reopened.profile, profile)
    }
}
