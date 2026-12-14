#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import QommonHealth

final class MacArchiveFlowTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    @MainActor
    private func makeStore(at directory: URL) throws -> ArchiveStore {
        let store = ArchiveStore(directory: directory)
        XCTAssertNil(store.loadError)
        try store.saveProfile(ArchiveProfile(name: "林安", birthDate: Date(timeIntervalSince1970: 0), sex: .female))
        return store
    }

    // Materialize the SwiftUI body in the app host. The original missing-store
    // crash happened only when the detail view was first laid out.
    @MainActor
    private func layout<V: View>(_ view: V, width: CGFloat, height: CGFloat) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: view.frame(width: width, height: height))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(host.window === window)
        XCTAssertGreaterThan(host.fittingSize.width, 0)
        XCTAssertGreaterThan(host.fittingSize.height, 0)
    }

    @MainActor
    func testNewRecordOpensInDesktopAndDetailWithoutEnvironmentStore() async throws {
        let directory = try temporaryDirectory()
        let store = try makeStore(at: directory)
        let selection = MacSelection()
        let draft = MacRecordDraft(record: nil, department: nil, directory: directory)
        draft.title = "  首次检查  "
        XCTAssertFalse(draft.canSave)
        XCTAssertNil(draft.save(in: store))
        draft.department = .breastSurgery
        let saved = try XCTUnwrap(draft.save(in: store))
        XCTAssertEqual(saved.title, "首次检查")
        XCTAssertTrue(saved.attachments.isEmpty)
        selection.selectSaved(saved)
        XCTAssertEqual(selection.recordID, saved.id)

        let reopened = ArchiveStore(directory: directory)
        let record = try XCTUnwrap(reopened.records.first)
        XCTAssertEqual(record, saved)
        let workspace = MacArchiveView(store: reopened, selection: selection, updater: MacUpdater())
        layout(workspace, width: 1180, height: 760)
        layout(MacRecordDetail(store: reopened, record: record, edit: {}), width: 460, height: 620)
        layout(MacRecordEditor(store: reopened, record: record, department: record.department) { _ in },
               width: 640, height: 500)
    }

    @MainActor
    func testImportEditReopenFilterAndExportBothRepresentations() async throws {
        let directory = try temporaryDirectory()
        let store = try makeStore(at: directory)
        let source = directory.appendingPathComponent("报告.txt")
        let bytes = Data("姓名：王清\n科室：乳腺科\n检查内容：原始记录".utf8)
        try bytes.write(to: source)
        let draft = MacRecordDraft(record: nil, department: .breastSurgery, directory: directory)
        draft.add([source])
        XCTAssertFalse(draft.canSave)
        await draft.waitForImports()
        XCTAssertNil(draft.errorMessage)
        XCTAssertEqual(draft.title, "报告")
        let saved = try XCTUnwrap(draft.save(in: store))
        draft.discard()
        let edit = MacRecordDraft(record: saved, department: nil, directory: directory)
        var item = try XCTUnwrap(edit.attachments.first)
        item.text = item.text.replacingOccurrences(of: "原始记录", with: "校正后的检查记录")
        edit.attachments = [item]
        edit.title = "复诊报告"
        edit.notes = " 已核对 "
        let edited = try XCTUnwrap(edit.save(in: store))
        XCTAssertEqual(edited.id, saved.id)
        XCTAssertEqual(edited.notes, "已核对")
        try store.saveRecord(HealthRecord(title: "其他科室报告", date: Date(), department: .surgery))

        let reopened = ArchiveStore(directory: directory)
        XCTAssertEqual(reopened.records.count, 2)
        let selection = MacSelection()
        selection.department = .breastSurgery
        selection.search = " 校正后的检查记录 "
        XCTAssertEqual(selection.items(in: reopened.records), [edited])
        selection.department = .surgery
        XCTAssertTrue(selection.items(in: reopened.records).isEmpty)
        selection.selectSaved(edited)
        XCTAssertNil(selection.department)
        XCTAssertTrue(selection.search.isEmpty)
        let record = try XCTUnwrap(reopened.records.first { $0.id == selection.recordID })

        let defaults = UserDefaults.standard
        let key = ReportTemplate.settingsKey
        let previous = defaults.object(forKey: key)
        defer { defaults.set(previous, forKey: key) }
        var template = ReportTemplate()
        template.fields = [
            .init(id: .department, label: "门诊"),
            .init(id: .name, label: "受检人"),
            .init(id: .findings, label: "检查记录")
        ]
        defaults.set(try JSONEncoder().encode(template), forKey: key)
        layout(MacRecordDetail(store: reopened, record: record, edit: {}), width: 680, height: 700)
        let reportURL = directory.appendingPathComponent("导出报告.txt")
        try MacExport.saveReport(record, profile: reopened.profile, to: reportURL)
        let text = try String(contentsOf: reportURL, encoding: .utf8)
        XCTAssertEqual(text, "门诊　乳腺科\n\n受检人　王清\n\n检查记录\n校正后的检查记录")

        let exported = directory.appendingPathComponent("原件副本.txt")
        try MacExport.saveOriginal(item, to: exported, directory: directory)
        XCTAssertEqual(try Data(contentsOf: exported), bytes)
        let original = try DocumentService.originalURL(for: item, in: directory)
        try FileManager.default.removeItem(at: original)
        XCTAssertThrowsError(try MacExport.saveOriginal(item, to: exported, directory: directory))
        XCTAssertEqual(try Data(contentsOf: exported), bytes)
        layout(MacRecordDetail(store: reopened, record: record, edit: {}), width: 510, height: 620)
        XCTAssertEqual(ArchiveStore(directory: directory).records.first { $0.id == record.id }, record)
    }

    @MainActor
    func testCancelMixedImportOnlyDiscardsNewOriginals() async throws {
        let directory = try temporaryDirectory()
        let store = try makeStore(at: directory)
        let file = directory.appendingPathComponent("已保存.txt")
        let bytes = Data("已保存的检查记录".utf8)
        try bytes.write(to: file)
        let draft = MacRecordDraft(record: nil, department: .breastSurgery, directory: directory)
        draft.add([file])
        await draft.waitForImports()
        let saved = try XCTUnwrap(draft.save(in: store))
        let old = try XCTUnwrap(saved.attachments.first)

        let invalid = directory.appendingPathComponent("空白.txt")
        try Data().write(to: invalid)
        let edit = MacRecordDraft(record: saved, department: nil, directory: directory)
        edit.attachments.removeAll()
        edit.add([invalid, file])
        await edit.waitForImports()
        XCTAssertNotNil(edit.errorMessage)
        let added = try XCTUnwrap(edit.attachments.first)
        XCTAssertNotEqual(old.storedName, added.storedName)
        edit.discard()
        XCTAssertThrowsError(try DocumentService.originalURL(for: added, in: directory))
        XCTAssertEqual(ArchiveStore(directory: directory).records, [saved])
        let original = try DocumentService.originalURL(for: old, in: directory)
        XCTAssertEqual(try Data(contentsOf: original), bytes)

        let cancelled = MacRecordDraft(record: nil, department: .surgery, directory: directory)
        cancelled.add([file, file])
        cancelled.discard()
        await cancelled.waitForImports()
        let folder = try ArchivePaths.attachmentsDirectory(in: directory)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [old.storedName])
    }

    @MainActor
    func testTypedTextKeepsUnicodeAndOriginalAfterEditing() async throws {
        let folder = try temporaryDirectory()
        let store = try makeStore(at: folder)
        let draft = MacRecordDraft(record: nil, department: .breastSurgery, directory: folder)
        let text = "姓名：王清\n科室：乳腺科\n\n检查内容：第一行\n第二行（左右）\n"
        XCTAssertThrowsError(try draft.addText(" \n\t", named: "空白"))
        XCTAssertTrue(draft.attachments.isEmpty)
        try draft.addText(text, named: "12/14 检查.TXT")
        let item = try XCTUnwrap(draft.attachments.first)
        let url = try DocumentService.originalURL(for: item, in: folder)
        XCTAssertEqual(draft.title, "12-14 检查")
        XCTAssertEqual(item.originalName, "12-14 检查.txt")
        XCTAssertEqual(try Data(contentsOf: url), Data(text.utf8))
        XCTAssertEqual(item.text, text.trimmingCharacters(in: .whitespacesAndNewlines))
        draft.attachments[0].text = "手工更正"
        let saved = try XCTUnwrap(draft.save(in: store))
        let reopened = ArchiveStore(directory: folder)
        XCTAssertEqual(reopened.records.first, saved)
        XCTAssertEqual(reopened.records.first?.attachments.first?.text, "手工更正")
        let output = folder.appendingPathComponent("导出.txt")
        try MacExport.saveOriginal(item, to: output, directory: folder)
        XCTAssertEqual(try Data(contentsOf: output), Data(text.utf8))
    }

    @MainActor
    func testDiscardAndFailedManualTextImportLeaveNoNewAttachments() async throws {
        let folder = try temporaryDirectory()
        let draft = MacRecordDraft(record: nil, department: .generalMedicine, directory: folder)
        draft.title = "本次就诊"
        try draft.addText("第一份", named: "")
        try draft.addText("第二份", named: "")
        XCTAssertEqual(draft.title, "本次就诊")
        XCTAssertEqual(draft.attachments.map(\.originalName), ["文本报告 1.txt", "文本报告 2.txt"])
        let saved = draft.attachments
        draft.discard()
        for item in saved {
            XCTAssertThrowsError(try DocumentService.originalURL(for: item, in: folder))
        }
        let blocked = folder.appendingPathComponent("非目录")
        try Data("文件".utf8).write(to: blocked)
        let broken = MacRecordDraft(record: nil, department: nil, directory: blocked)
        XCTAssertThrowsError(try broken.addText("内容", named: "报告"))
        XCTAssertTrue(broken.attachments.isEmpty)
        XCTAssertTrue(broken.title.isEmpty)
        XCTAssertEqual(try Data(contentsOf: blocked), Data("文件".utf8))
    }

    @MainActor
    func testEditingTitlePreservesReportFieldOverrides() async throws {
        let folder = try temporaryDirectory()
        let store = try makeStore(at: folder)
        var record = HealthRecord(title: "初诊", date: Date(), department: .generalMedicine)
        record.reportOverrides = ["findings": "手动填写的检查内容"]
        try store.saveRecord(record)
        let draft = MacRecordDraft(record: record, department: record.department, directory: folder)
        draft.title = "更新标题"
        let saved = try XCTUnwrap(draft.save(in: store))
        XCTAssertEqual(saved.reportOverrides, record.reportOverrides)
        XCTAssertEqual(ArchiveStore(directory: folder).records.first?.reportOverrides, record.reportOverrides)
    }

    @MainActor
    func testComparingAndEditingReportsKeepsEveryOriginalAndRecordIndependent() async throws {
        let folder = try temporaryDirectory()
        let store = try makeStore(at: folder)
        let draft = MacRecordDraft(record: nil, department: .breastSurgery, directory: folder)
        try draft.addText("姓名：林青\n检查内容：初次记录", named: "检查")
        try draft.addText("检查内容：复查记录", named: "检查")
        let first = try XCTUnwrap(draft.save(in: store))
        let second = HealthRecord(title: "另一份档案", date: Date(), department: .physicalExam)
        try store.saveRecord(second)
        let template = ReportTemplate()
        let columns = MacReportColumn.make(records: [first, second], profile: store.profile, template: template)
        XCTAssertEqual(columns.count, 3)
        XCTAssertEqual(Set(columns.map(\.id)).count, 3)
        XCTAssertEqual(columns.first?.values[.name], "林青")
        guard columns.count == 3 else { return }
        var edits = MacReportEdits()
        edits.set("更新姓名", for: .name, in: columns[0])
        edits.set("更新检查内容", for: .findings, in: columns[1])
        edits.set("跨档案校正", for: .notes, in: columns[2])
        XCTAssertEqual(edits.value(.name, in: columns[1]), "林安")
        try edits.save(to: store, template: template)
        let reopened = ArchiveStore(directory: folder)
        let a = try XCTUnwrap(reopened.records.first { $0.id == first.id })
        let b = try XCTUnwrap(reopened.records.first { $0.id == second.id })
        let reports = MacReportColumn.make(records: [a, b], profile: reopened.profile, template: template)
        XCTAssertEqual(reports.map(\.id), columns.map(\.id))
        XCTAssertEqual(reports[0].values[.name], "更新姓名")
        XCTAssertEqual(reports[1].values[.findings], "更新检查内容")
        XCTAssertEqual(reports[2].values[.notes], "跨档案校正")
        XCTAssertEqual(a.attachments.map(\.text), first.attachments.map(\.text))
        XCTAssertTrue(template.render(record: a, profile: reopened.profile).contains("更新检查内容"))
        XCTAssertEqual(MacReportColumn.make(records: [], profile: nil, template: template).count, 0)
    }
}
#endif
