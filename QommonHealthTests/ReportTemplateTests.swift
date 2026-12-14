import XCTest
@testable import QommonHealth

final class ReportTemplateTests: XCTestCase {
    private let profile = ArchiveProfile(name: "陈安", birthDate: .distantPast, sex: .unspecified)

    private func report(_ text: String, name: String = "报告.pdf") -> ArchiveAttachment {
        ArchiveAttachment(originalName: name, storedName: "document.pdf", text: text)
    }

    private func record(_ attachments: [ArchiveAttachment]) -> HealthRecord {
        HealthRecord(title: "年度体检", date: Date(timeIntervalSince1970: 1_700_000_000),
                     department: .physicalExam, notes: "个人备注", attachments: attachments)
    }

    func testUsesExplicitReportFieldsPreservingOtherResultsAndSource() {
        let scan = report("患者姓名：王晓  申请科室: 乳腺科\n检查内容：超声检查\n测量 3.5 × 4.1 mm\n结论见原件")
        let item = record([scan])
        let text = ReportTemplate().render(record: item, profile: profile)
        XCTAssertTrue(text.hasPrefix("姓名　王晓\n\n科室　乳腺科\n\n检查内容\n超声检查"), text)
        XCTAssertTrue(text.contains("测量 3.5 × 4.1 mm\n结论见原件"))
        XCTAssertTrue(text.contains("个人备注"))
        XCTAssertTrue(text.contains("报告.pdf"))
        XCTAssertEqual(item.attachments.first?.text, scan.text)
    }

    func testSavedFieldOrderLabelsAndVisibilityApplyToUnlabeledReports() throws {
        var template = ReportTemplate()
        template.move(.department, by: -1)
        template.move(.department, by: -1)
        template.fields[0].label = "就诊科室"
        template.fields[1].visible = false
        let restored = ReportTemplate.load(try JSONEncoder().encode(template))
        XCTAssertEqual(restored, template)
        let output = restored.render(record: record([report("血常规\n第 2 页")]), profile: profile)
        XCTAssertTrue(output.hasPrefix("就诊科室　体检科\n\n检查内容\n血常规\n第 2 页"), output)
        XCTAssertFalse(output.contains(profile.name))
    }

    func testAttachmentsAreFormattedSeparatelyAndMissingFieldsUseFallbacks() {
        let one = report("姓名：林安\n第一份检查", name: "一.pdf")
        let two = report("科室：乳腺科\n第二份检查", name: "二.pdf")
        let item = record([one, two])
        let template = ReportTemplate()
        let selected = template.render(record: item, profile: profile, attachment: two)
        XCTAssertTrue(selected.hasPrefix("姓名　陈安\n\n科室　乳腺科"))
        XCTAssertFalse(selected.contains("一.pdf"))
        let all = template.render(record: item, profile: profile)
        XCTAssertTrue(all.hasPrefix("姓名　林安\n\n科室　体检科"))
        XCTAssertTrue(all.contains("第一份检查"))
        XCTAssertTrue(all.hasSuffix(selected))
        let notesOnly = template.render(record: record([]), profile: nil)
        XCTAssertTrue(notesOnly.contains("个人备注"))
        XCTAssertTrue(notesOnly.contains("年度体检"))
    }

    func testMalformedPreferencesAndDuplicateFieldIDsCannotBreakRendering() throws {
        XCTAssertEqual(ReportTemplate.load(Data("invalid".utf8)), ReportTemplate())
        var broken = ReportTemplate()
        broken.fields = [.init(id: .name), .init(id: .name)]
        let repaired = ReportTemplate.load(try JSONEncoder().encode(broken))
        XCTAssertEqual(repaired.fields.map(\.id), ReportTemplate.Kind.allCases)
        broken.fields = [.init(id: .date, visible: false)]
        XCTAssertEqual(ReportTemplate.load(try JSONEncoder().encode(broken)), ReportTemplate())
    }

    func testReportFieldsRemainIndependentAfterEditingAndReordering() throws {
        let first = report("姓名：王晓\n科室：乳腺科\n检查内容：检查一", name: "第一份.pdf")
        let second = report("检查二", name: "第二份.pdf")
        var item = record([first, second])
        var template = ReportTemplate()
        try template.apply([.name: "高安", .department: "外科", .findings: "第一行\n第二行", .notes: "",
                            .date: "2024-01-12", .title: "检查记录", .source: "首份"],
                           to: &item, profile: profile, attachmentID: first.id)
        let edited = template.values(record: item, profile: profile, attachment: item.attachments[0])
        XCTAssertEqual(edited[.name], "高安")
        XCTAssertEqual(edited[.department], "外科")
        XCTAssertEqual(edited[.findings], "第一行\n第二行")
        XCTAssertEqual(edited[.notes], "")
        XCTAssertEqual(edited[.date], "2024-01-12")
        XCTAssertEqual(edited[.title], "检查记录")
        XCTAssertEqual(edited[.source], "首份")
        XCTAssertEqual(item.attachments[0].text, first.text)
        XCTAssertEqual(item.attachments[0].originalName, first.originalName)
        XCTAssertEqual(item.attachments[1], second)
        XCTAssertNil(item.reportOverrides)
        template.move(.department, by: -1)
        template.fields[0].label = "送检科室"
        template.fields[1].visible = false
        XCTAssertEqual(template.visibleFields.map(\.id), [.department, .findings, .date, .title, .notes, .source])
        let text = template.render(record: item, profile: profile)
        XCTAssertTrue(text.hasPrefix("送检科室　外科\n\n检查内容\n第一行\n第二行"))
        XCTAssertFalse(text.contains("高安"))
        XCTAssertTrue(text.contains("检查二"))
        try template.apply([.department: "乳腺科"], to: &item, profile: profile, attachmentID: first.id)
        XCTAssertNil(item.attachments[0].reportOverrides?["department"])
        XCTAssertEqual(item.attachments[0].reportOverrides?["name"], "高安")
        let preserved = item
        XCTAssertThrowsError(try template.apply([.findings: "无效"], to: &item, profile: profile))
        XCTAssertThrowsError(try template.apply([.findings: "无效"], to: &item, profile: profile, attachmentID: UUID()))
        XCTAssertEqual(item, preserved)
    }

    func testOlderRecordsDecodeAndDoNotCopyOverridesBetweenReports() throws {
        let legacy = Data(#"{"id":"3D70B376-289D-4214-AB3A-33EFFDA0BA4A","title":"旧档案","date":100,"department":"physicalExam","notes":"原备注","attachments":[{"id":"FB598351-0C1A-489C-95A3-0DC900A9856B","originalName":"报告.pdf","storedName":"saved.pdf","text":"原文","pageCount":1}]}"#.utf8)
        var item = try JSONDecoder().decode(HealthRecord.self, from: legacy)
        XCTAssertNil(item.reportOverrides)
        XCTAssertNil(item.attachments.first?.reportOverrides)
        let template = ReportTemplate()
        let document = try XCTUnwrap(item.attachments.first)
        item.attachments = []
        try template.apply([.findings: "输入的检查内容", .name: "李安"], to: &item, profile: profile)
        XCTAssertTrue(template.render(record: item, profile: profile).contains("输入的检查内容"))
        item.attachments = [document]
        let values = template.values(record: item, profile: profile, attachment: document)
        XCTAssertEqual(values[.name], profile.name)
        XCTAssertEqual(values[.findings], "原文")
    }

    @MainActor
    func testComparisonEditsSaveAtomicallyAcrossRecordsAndSurviveRestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ArchiveStore(directory: directory)
        try store.saveProfile(profile)
        let template = ReportTemplate()
        var first = record([report("第一次"), report("第二次")])
        var second = record([])
        second.date = first.date.addingTimeInterval(10)
        try store.saveRecord(first)
        try store.saveRecord(second)
        let original = store.records
        let reportID = first.attachments[0].id
        try template.apply([.findings: "已修改"], to: &first, profile: profile, attachmentID: reportID)
        try template.apply([.name: "李安", .findings: "文字录入"], to: &second, profile: profile)
        var stale = first
        stale.attachments.removeLast()
        XCTAssertThrowsError(try store.saveReportEdits([second, stale]))
        XCTAssertThrowsError(try store.saveReportEdits([first, second, second]))
        XCTAssertThrowsError(try store.saveReportEdits([second, record([])]))
        stale = first
        stale.attachments[0].id = UUID()
        XCTAssertThrowsError(try store.saveReportEdits([second, stale]))
        stale = first
        stale.attachments.append(stale.attachments[0])
        XCTAssertThrowsError(try store.saveReportEdits([second, stale]))
        XCTAssertEqual(store.records, original)
        XCTAssertEqual(ArchiveStore(directory: directory).records, original)

        first.attachments.reverse()
        first.title = "无关的改动"
        first.attachments[1].text = "原件不能被覆盖"
        try store.saveReportEdits([first, second])
        let reopened = ArchiveStore(directory: directory)
        XCTAssertEqual(reopened.records.map(\.id), original.map(\.id))
        XCTAssertEqual(reopened.records[0], second)
        let restored = reopened.records[1]
        XCTAssertEqual(restored.title, original[1].title)
        XCTAssertEqual(restored.attachments.map(\.text), ["第一次", "第二次"])
        XCTAssertEqual(restored.attachments.first?.id, reportID)
        XCTAssertEqual(restored.attachments[0].reportOverrides?["findings"], "已修改")
        XCTAssertNil(restored.attachments[1].reportOverrides)
        XCTAssertTrue(template.render(record: restored, profile: profile).contains("已修改"))
    }
}
