import Foundation
import SwiftUI

/// The template is shared. Each report keeps its own edits in the archive.
struct ReportTemplate: Codable, Equatable {
    enum Kind: String, CaseIterable, Codable {
        case name, department, findings, date, title, notes, source

        var title: String {
            switch self {
            case .name: "姓名"
            case .department: "科室"
            case .findings: "检查内容"
            case .date: "档案日期"
            case .title: "档案名称"
            case .notes: "备注"
            case .source: "来源文件"
            }
        }
    }

    struct Field: Identifiable, Codable, Equatable {
        let id: Kind
        var label = ""
        var visible = true

        var heading: String {
            let value = label.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? id.title : value
        }
    }

    static let settingsKey = "QommonHealth.reportTemplate.v1"
    var fields = Kind.allCases.map { Field(id: $0) }

    static var current: Self {
        load(UserDefaults.standard.data(forKey: settingsKey))
    }

    static func load(_ data: Data?) -> Self {
        guard let data, let saved = try? JSONDecoder().decode(Self.self, from: data),
              saved.fields.contains(where: \.visible) else { return Self() }
        // Make old settings safe for ForEach, even after introducing another field.
        var seen = Set<Kind>()
        var result = Self()
        result.fields = saved.fields.filter { seen.insert($0.id).inserted }
        for kind in Kind.allCases where !seen.contains(kind) {
            result.fields.append(Field(id: kind, visible: false))
        }
        return result.fields.contains(where: \.visible) ? result : Self()
    }

    mutating func move(_ id: Kind, by offset: Int) {
        guard let index = fields.firstIndex(where: { $0.id == id }),
              fields.indices.contains(index + offset) else { return }
        fields.swapAt(index, index + offset)
    }

    var visibleFields: [Field] { fields.filter(\.visible) }

    private func automaticValues(record: HealthRecord, profile: ArchiveProfile?,
                                 attachment: ArchiveAttachment?) -> [Kind: String] {
        let report = ReportText(attachment?.text ?? "")
        let dateStyle = Date.FormatStyle(date: .long, time: .omitted).locale(Locale(identifier: "zh_CN"))
        let reportDate: Date?
        if let attachment {
            reportDate = ReportOrder.automaticDate(for: attachment)
        } else {
            reportDate = ReportOrder.automaticDate(for: record)
        }
        return [
            .name: report.name ?? profile?.name ?? "",
            .department: report.department ?? record.department.title,
            .findings: report.findings,
            .date: (reportDate ?? record.date).formatted(dateStyle),
            .title: record.title,
            .notes: record.notes,
            .source: attachment?.originalName ?? ""
        ]
    }

    func values(record: HealthRecord, profile: ArchiveProfile?,
                attachment: ArchiveAttachment? = nil) -> [Kind: String] {
        var result = automaticValues(record: record, profile: profile, attachment: attachment)
        let overrides = attachment == nil ? record.reportOverrides : attachment?.reportOverrides
        for (key, value) in overrides ?? [:] {
            if let kind = Kind(rawValue: key) { result[kind] = value }
        }
        return result
    }

    /// Save only intentional differences. An empty string explicitly clears a field.
    func apply(_ editedValues: [Kind: String], to record: inout HealthRecord,
               profile: ArchiveProfile?, attachmentID: UUID? = nil) throws {
        let index = record.attachments.firstIndex { $0.id == attachmentID }
        guard index != nil || (attachmentID == nil && record.attachments.isEmpty) else {
            throw ArchiveError.changedReport
        }
        let document = index.map { record.attachments[$0] }
        let source = automaticValues(record: record, profile: profile, attachment: document)
        let existing = document == nil ? record.reportOverrides : document?.reportOverrides
        var overrides = existing ?? [:]
        for (kind, value) in editedValues {
            overrides[kind.rawValue] = value == source[kind] ? nil : value
        }
        if let index {
            record.attachments[index].reportOverrides = overrides.isEmpty ? nil : overrides
        } else {
            record.reportOverrides = overrides.isEmpty ? nil : overrides
        }
    }

    func render(record: HealthRecord, profile: ArchiveProfile?, attachment: ArchiveAttachment? = nil) -> String {
        func format(_ document: ArchiveAttachment?) -> String {
            let contents = values(record: record, profile: profile, attachment: document)
            var lines: [String] = []
            let customHeading = document == nil ? record.reportHeading : document?.reportHeading
            if let heading = customHeading?.trimmingCharacters(in: .whitespacesAndNewlines), !heading.isEmpty {
                lines.append(heading)
            }
            for field in visibleFields {
                guard let value = contents[field.id], !value.isEmpty else { continue }
                let separator = field.id == .findings || value.contains("\n") ? "\n" : "　"
                lines.append(field.heading + separator + value)
            }
            return lines.isEmpty ? "所选字段暂无内容" : lines.joined(separator: "\n\n")
        }
        if let attachment { return format(attachment) }
        if record.attachments.isEmpty { return format(nil) }
        return ReportOrder.ordered(record.attachments, manual: record.manualReportOrder == true)
            .map { format($0) }.joined(separator: "\n\n────────\n\n")
    }
}

/// Extract only explicit metadata. Preserve every other line, including measurements and impressions.
private struct ReportText {
    var name: String?
    var department: String?
    var findings = ""

    private static let headers = try? NSRegularExpression(
        pattern: #"(?m)(?:^|(?<=[\s，,；;|]))(患者姓名|病人姓名|受检人姓名|受检者姓名|姓名|送检科室|申请科室|开单科室|就诊科室|检查科室|科室|科别)(?:[ \t　]*[：:][ \t　]*|[ \t　]+)([^\s：:，,；;|]{1,32})(?=$|[\s，,；;|])"#
    )

    init(_ text: String) {
        let raw = text as NSString
        let matches = Self.headers?.matches(in: text, range: NSRange(location: 0, length: raw.length)) ?? []
        var omitted: [NSRange] = []
        for match in matches {
            let key = raw.substring(with: match.range(at: 1))
            let value = raw.substring(with: match.range(at: 2))
            if key.hasSuffix("姓名") {
                guard name == nil || name == value else { continue }
                name = value
            } else {
                guard department == nil || department == value else { continue }
                department = value
            }
            omitted.append(match.range)
        }
        let remainder = NSMutableString(string: text)
        for range in omitted.reversed() { remainder.deleteCharacters(in: range) }
        let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，,；;|"))
        findings = (remainder as String).trimmingCharacters(in: edges)
            .replacingOccurrences(of: #"^检查内容[ \t　]*[：:]\s*"#, with: "", options: .regularExpression)
    }
}

struct FormattedReportView: View {
    let record: HealthRecord
    let profile: ArchiveProfile?
    var attachment: ArchiveAttachment? = nil
    @AppStorage(ReportTemplate.settingsKey) private var saved = Data()

    var body: some View {
        Text(verbatim: ReportTemplate.load(saved).render(record: record, profile: profile, attachment: attachment))
            .lineSpacing(4)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ReportTemplateEditor: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ReportTemplate.settingsKey) private var saved = Data()
    @State private var draft = ReportTemplate.current
    @State private var saveFailed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Text("报告模板").font(.headline)
                Spacer()
                Button("保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!draft.fields.contains(where: \.visible))
            }
            .padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("用箭头调整顺序，点字段名可改标题。保存后，报告预览和文字导出都会采用这套格式。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ForEach($draft.fields) { $field in
                        fieldRow($field)
                        Divider()
                    }
                    Button("恢复默认模板") { draft = ReportTemplate() }
                    Text("排版预览").font(.headline).padding(.top, 8)
                    if draft.fields.contains(where: \.visible) {
                        Text(verbatim: draft.render(record: Self.example, profile: nil))
                            .lineSpacing(3)
                    } else {
                        Text("请至少显示一个字段。").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(20)
            }
        }
        #if os(macOS)
        .frame(minWidth: 470, idealWidth: 570, minHeight: 400, idealHeight: 620)
        #endif
        .alert("模板保存失败，请重试", isPresented: $saveFailed) {
            Button("好") { saveFailed = false }
        }
    }

    private func fieldRow(_ field: Binding<ReportTemplate.Field>) -> some View {
        let id = field.wrappedValue.id
        return HStack(spacing: 10) {
            Toggle("显示\(id.title)", isOn: field.visible)
                .toggleStyle(.switch)
                .labelsHidden()
            VStack(alignment: .leading, spacing: 3) {
                if field.wrappedValue.heading != id.title {
                    Text(id.title).font(.caption).foregroundStyle(.secondary)
                }
                TextField(id.title, text: field.label)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("\(id.title)的显示标题")
            }
            Button { draft.move(id, by: -1) } label: {
                Image(systemName: "chevron.up").frame(width: 32, height: 32)
            }
            .buttonStyle(.borderless)
            .disabled(draft.fields.first?.id == id)
            .accessibilityLabel("上移\(id.title)")
            Button { draft.move(id, by: 1) } label: {
                Image(systemName: "chevron.down").frame(width: 32, height: 32)
            }
            .buttonStyle(.borderless)
            .disabled(draft.fields.last?.id == id)
            .accessibilityLabel("下移\(id.title)")
        }
    }

    private func save() {
        do {
            saved = try JSONEncoder().encode(draft)
            dismiss()
        } catch {
            saveFailed = true
        }
    }

    private static let example = HealthRecord(
        title: "年度体检", date: Date(), department: .physicalExam, notes: "已归档",
        attachments: [ArchiveAttachment(originalName: "体检报告.pdf", storedName: "sample.pdf",
                                        text: "姓名：林安\n科室：体检科\n检查内容：身高、体重")]
    )
}
