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
}
