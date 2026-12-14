import Foundation
import XCTest
@testable import QommonHealth

final class ReportOrderTests: XCTestCase {
    private func attachment(_ name: String, _ text: String = "") -> ArchiveAttachment {
        ArchiveAttachment(originalName: name, storedName: UUID().uuidString + ".txt", text: text)
    }

    private func record(_ title: String, _ items: [ArchiveAttachment]) -> HealthRecord {
        HealthRecord(title: title, date: Date(timeIntervalSince1970: 0),
                     department: .breastSurgery, attachments: items)
    }

    private func key(_ record: HealthRecord, _ item: ArchiveAttachment? = nil) -> ReportKey {
        ReportKey(recordID: record.id, attachmentID: item?.id)
    }

    @MainActor
    private func makeStore() throws -> ArchiveStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = ArchiveStore(directory: folder)
        try store.saveProfile(ArchiveProfile(name: "测试", birthDate: .distantPast, sex: .unspecified))
        return store
    }

    func testDatesAreExplicitGregorianAndStableForTiesAndUnknowns() throws {
        let a = attachment("2022-01-02.pdf", "出生日期：1990/02/01\n报告日期：2024年 2 月 29 日")
        let b = attachment("旧检查.jpg", "检查时间 2024/2/29 09:00")
        let c = attachment("报告.pdf", "就诊日期：2023.12.31")
        let d = attachment("报告20240302.txt")
        let unknown = attachment("无日期.txt", "患者出生日期：1970-01-01")
        let invalid = attachment("2023-02-29.pdf", "检查日期 2024-13-01")
        XCTAssertNil(ReportOrder.date(for: unknown))
        XCTAssertNil(ReportOrder.date(for: invalid))
        let input = [unknown, d, b, invalid, a, c]
        XCTAssertEqual(ReportOrder.ordered(input, manual: false), [c, b, a, d, unknown, invalid])
        XCTAssertEqual(ReportOrder.ordered(input, manual: true), input)
        let template = ReportTemplate()
        let archived = record("档案", [a])
        let display = template.values(record: archived, profile: nil, attachment: a)
        let date = try XCTUnwrap(ReportOrder.date(for: a))
        let formatter = Date.FormatStyle(date: .long, time: .omitted).locale(Locale(identifier: "zh_CN"))
        XCTAssertEqual(display[.date], date.formatted(formatter))
        XCTAssertEqual(Calendar(identifier: .gregorian).component(.year, from: date), 2024)
    }

    @MainActor
    func testDraggingColumnsSynchronizesEachRecordAndManualBlockEdits() async throws {
        let store = try makeStore()
        let a = attachment("2025-01-02.txt")
        let b = attachment("2025-01-04.txt")
        let c = attachment("2025-01-01.txt")
        let d = attachment("2025-01-03.txt")
        let first = record("初诊", [b, a])
        let second = record("复查", [d, c])
        try store.saveRecord(first)
        try store.saveRecord(second)
        let selected = [first, second]
        let automatic = [key(second, c), key(first, a), key(second, d), key(first, b)]
        XCTAssertEqual(store.reportOrder(for: selected), automatic)
        let dragged = [key(first, b), key(second, d), key(first, a), key(second, c)]
        try store.saveReportOrder(dragged)
        XCTAssertTrue(store.hasManualReportOrder(for: selected))
        XCTAssertEqual(store.reportOrder(for: selected), dragged)
        let reopened = ArchiveStore(directory: store.directory)
        var edit = try XCTUnwrap(reopened.records.first { $0.id == first.id })
        XCTAssertEqual(edit.attachments, [b, a])
        XCTAssertEqual(reopened.records.first { $0.id == second.id }?.attachments, [d, c])
        XCTAssertEqual(reopened.reportOrder(for: [second, first]), dragged)
        edit.attachments.reverse()
        try reopened.saveRecord(edit)
        let blockOrder = [key(first, a), key(second, d), key(first, b), key(second, c)]
        XCTAssertEqual(reopened.reportOrder(for: selected), blockOrder)
        try reopened.resetReportOrder(for: selected)
        let reset = ArchiveStore(directory: store.directory)
        XCTAssertFalse(reset.hasManualReportOrder(for: selected))
        XCTAssertEqual(reset.reportOrder(for: selected), automatic)
        XCTAssertEqual(reset.records.first { $0.id == second.id }?.attachments, [c, d])
    }

    @MainActor
    func testEditsUpdateAutomaticDatesPreserveRichTextAndDoNotMutateTheOriginal() async throws {
        let store = try makeStore()
        let a = attachment("报告A.txt", "报告日期：2024-02-01\n检查内容：原始文字")
        let b = attachment("报告B.txt", "检查日期：2024-12-15")
        var item = record("乳腺科", [a, b])
        let data = Data([1, 3, 7])
        item.notesStyles = data
        item.attachments[0].textStyles = data
        try store.saveRecord(item)
        let template = ReportTemplate()
        try template.apply([.date: "2025年1月1日", .findings: "校正内容"], to: &item,
                           profile: store.profile, attachmentID: a.id)
        item.attachments[0].reportHeading = "年度复查"
        item.attachments[0].reportStyles = ["findings": data]
        try store.saveReportEdits([item])
        let reopened = ArchiveStore(directory: store.directory)
        let restored = try XCTUnwrap(reopened.records.first)
        XCTAssertEqual(restored.attachments.map(\.id), [b.id, a.id])
        let changed = try XCTUnwrap(restored.attachments.last)
        XCTAssertEqual(restored.notesStyles, data)
        XCTAssertEqual(changed.text, a.text)
        XCTAssertEqual(changed.textStyles, data)
        XCTAssertEqual(changed.reportStyles?["findings"], data)
        let output = template.render(record: restored, profile: reopened.profile)
        XCTAssertTrue(output.contains("年度复查\n\n"))
        XCTAssertTrue(output.contains("校正内容"))
        let first = try XCTUnwrap(output.range(of: "报告B.txt"))
        let last = try XCTUnwrap(output.range(of: "年度复查"))
        XCTAssertLessThan(first.lowerBound, last.lowerBound)
    }

    @MainActor
    func testEmptyRecordHeadingAndInvalidMovesCannotDropColumns() async throws {
        let store = try makeStore()
        var empty = record("无附件", [])
        empty.reportHeading = "复查 2024-01-01"
        empty.reportStyles = ["heading": Data([2])]
        let a = attachment("2024-02-01.pdf")
        let b = attachment("2023-02-01.pdf")
        var item = record("有附件", [a, b])
        try store.saveRecord(empty)
        try store.saveRecord(item)
        let selected = [item, empty]
        let automatic = [key(item, b), key(empty), key(item, a)]
        XCTAssertEqual(store.reportOrder(for: selected), automatic)
        XCTAssertThrowsError(try store.saveReportOrder([key(item, a), key(empty)]))
        XCTAssertThrowsError(try store.saveReportOrder([key(item, a), key(item, a), key(empty)]))
        XCTAssertThrowsError(try store.saveReportOrder([key(empty, a)]))
        XCTAssertEqual(ArchiveStore(directory: store.directory).reportOrder(for: selected), automatic)
        try store.saveReportOrder([key(item, a), key(empty), key(item, b)])
        item.manualReportOrder = false
        try store.saveRecord(item)
        XCTAssertEqual(store.reportOrder(for: selected), automatic)
        try store.deleteRecord(id: item.id)
        let reopened = ArchiveStore(directory: store.directory)
        XCTAssertEqual(reopened.reportOrder(for: reopened.records), [key(empty)])
        XCTAssertEqual(reopened.records.first?.reportStyles, empty.reportStyles)
        let exported = ReportTemplate().render(record: try XCTUnwrap(reopened.records.first), profile: reopened.profile)
        XCTAssertTrue(exported.hasPrefix("复查 2024-01-01\n\n"))
    }
}
