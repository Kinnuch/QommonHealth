import SwiftUI

/// A column is one source document, or the record itself when it has no documents.
struct MacReportColumn: Identifiable {
    struct ID: Hashable {
        let record: UUID
        let attachment: UUID?
    }

    let id: ID
    let heading: String
    let context: String
    let values: [ReportTemplate.Kind: String]

    static func make(records: [HealthRecord], profile: ArchiveProfile?, template: ReportTemplate) -> [Self] {
        records.flatMap { record in
            let sources: [ArchiveAttachment?] = record.attachments.isEmpty ? [nil] : record.attachments.map { $0 }
            return sources.map { item in
                let date = record.date.formatted(Date.FormatStyle(date: .numeric, time: .omitted)
                    .locale(Locale(identifier: "zh_CN")))
                let name = item.map { ($0.originalName as NSString).deletingPathExtension }
                let caption = name == nil || name == record.title ? date : record.title + " · " + date
                return Self(id: ID(record: record.id, attachment: item?.id),
                            heading: name ?? record.title, context: caption,
                            values: template.values(record: record, profile: profile, attachment: item))
            }
        }
    }
}

struct MacReportEdits {
    typealias Fields = [ReportTemplate.Kind: String]
    private var changes: [MacReportColumn.ID: Fields] = [:]

    func value(_ kind: ReportTemplate.Kind, in column: MacReportColumn) -> String {
        changes[column.id]?[kind] ?? column.values[kind] ?? ""
    }

    mutating func set(_ value: String, for kind: ReportTemplate.Kind, in column: MacReportColumn) {
        changes[column.id, default: [:]][kind] = value
    }

    @MainActor
    func save(to store: ArchiveStore, template: ReportTemplate) throws {
        var records: [UUID: HealthRecord] = [:]
        for (id, fields) in changes {
            guard var record = records[id.record] ?? store.records.first(where: { $0.id == id.record }) else {
                throw CocoaError(.fileNoSuchFile)
            }
            try template.apply(fields, to: &record, profile: store.profile, attachmentID: id.attachment)
            records[id.record] = record
        }
        if !records.isEmpty { try store.saveReportEdits(Array(records.values)) }
    }
}

enum MacReportMode: String {
    case sequential, table
}

struct MacReportPane: View {
    @ObservedObject var store: ArchiveStore
    let record: HealthRecord
    @Binding var editing: Bool
    @Binding var showsTemplate: Bool
    let width: CGFloat
    @AppStorage(ReportTemplate.settingsKey) private var savedTemplate = Data()
    @AppStorage("QommonHealth.macReportMode") private var mode = MacReportMode.sequential
    @State private var comparisons: [UUID] = []
    @State private var edits = MacReportEdits()
    @State private var saveFailure: String?

    private var template: ReportTemplate { ReportTemplate.load(savedTemplate) }

    private var displayedRecords: [HealthRecord] {
        guard mode == .table else { return [record] }
        let available = Dictionary(uniqueKeysWithValues: store.records.map { ($0.id, $0) })
        return [record] + comparisons.compactMap { available[$0] }
    }

    var body: some View {
        let layout = template
        let reports = MacReportColumn.make(records: displayedRecords, profile: store.profile, template: layout)
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Picker("显示方式", selection: $mode) {
                    Text("顺序").tag(MacReportMode.sequential)
                    Text("表格").tag(MacReportMode.table)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 116)
                .accessibilityIdentifier("reportMode")
                Spacer(minLength: 2)
                if editing {
                    Button("取消") { endEditing() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("cancelReportEdits")
                    Button("保存") {
                        do {
                            try edits.save(to: store, template: layout)
                            endEditing()
                        } catch {
                            saveFailure = error.localizedDescription
                        }
                    }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("saveReportEdits")
                } else {
                    Button { showsTemplate = true } label: {
                        Label("模板", systemImage: "list.number")
                    }
                    .buttonStyle(.borderless)
                    .help("调整报告模板")
                    Button { editing = true } label: {
                        Label("编辑报告", systemImage: "pencil")
                    }
                    .accessibilityIdentifier("editReport")
                }
            }
            if mode == .table {
                if store.records.count > 1 {
                    HStack {
                        Text("\(reports.count) 份报告").font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        comparisonMenu.disabled(editing)
                    }
                }
                comparisonTable(reports, layout.visibleFields)
            } else {
                ForEach(reports) { report in
                    if reports.count > 1 {
                        if report.id != reports.first?.id {
                            Divider().padding(.vertical, 5)
                        }
                        Text(verbatim: report.heading)
                            .font(.system(size: 18, weight: .semibold, design: .serif))
                            .foregroundStyle(MacTheme.accent)
                    }
                    sequential(report, fields: layout.visibleFields)
                }
            }
        }
        .alert("无法保存报告", isPresented: Binding(
            get: { saveFailure != nil }, set: { if !$0 { saveFailure = nil } }
        )) {
            Button("好") { saveFailure = nil }
        } message: { Text(saveFailure ?? "") }
    }

    private func endEditing() {
        editing = false
        edits = MacReportEdits()
    }

    private var comparisonMenu: some View {
        Menu {
            ForEach(store.records.filter { $0.id != record.id }) { item in
                Button {
                    if comparisons.contains(item.id) {
                        comparisons.removeAll { $0 == item.id }
                    } else {
                        comparisons.append(item.id)
                    }
                } label: {
                    let date = item.date.formatted(.dateTime.year().month().day())
                    Label(item.title + " · " + date,
                          systemImage: comparisons.contains(item.id) ? "checkmark" : "plus")
                }
            }
            if !comparisons.isEmpty {
                Divider()
                Button("仅显示当前档案") { comparisons.removeAll() }
            }
        } label: {
            Label("选择对比档案", systemImage: "plus")
        }
        .fixedSize()
        .accessibilityIdentifier("compareRecords")
    }

    @ViewBuilder
    private func sequential(_ report: MacReportColumn, fields: [ReportTemplate.Field]) -> some View {
        let shown = fields.filter { editing || !(report.values[$0.id] ?? "").isEmpty }
        if shown.isEmpty {
            Text("所选字段暂无内容").foregroundStyle(.secondary)
        }
        VStack(alignment: .leading, spacing: 16) {
            ForEach(shown) { field in
                if field.id == .findings || field.id == .notes {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            fieldLabel(field)
                            Rectangle().fill(MacTheme.accent.opacity(0.18)).frame(height: 1)
                        }
                        cell(report, field, compact: false)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        fieldLabel(field).frame(width: 78, alignment: .leading)
                        cell(report, field, compact: false)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fieldLabel(_ field: ReportTemplate.Field) -> some View {
        Text(verbatim: field.heading)
            .font(.system(size: 12, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(field.id == .findings ? MacTheme.accent : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func valueFont(_ kind: ReportTemplate.Kind, compact: Bool) -> Font {
        switch kind {
        case .name: .system(size: compact ? 16 : 22, weight: .medium, design: .serif)
        case .department: .system(size: compact ? 14 : 16, weight: .semibold)
        case .findings: .system(size: compact ? 14 : 16)
        case .notes: .system(size: compact ? 13 : 15)
        case .title: .system(size: compact ? 14 : 15, weight: .medium)
        case .date, .source: .system(size: 13)
        }
    }

    @ViewBuilder
    private func cell(_ report: MacReportColumn, _ field: ReportTemplate.Field, compact: Bool) -> some View {
        let kind = field.id
        if editing {
            let input = Binding<String>(
                get: { edits.value(kind, in: report) },
                set: { edits.set($0, for: kind, in: report) }
            )
            if kind == .findings || kind == .notes || input.wrappedValue.contains("\n") {
                TextEditor(text: input)
                    .font(.system(size: 14)).lineSpacing(4)
                    .frame(height: kind == .findings ? 124 : 72)
                    .padding(4)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.3)))
                    .accessibilityLabel(field.heading)
                    .accessibilityIdentifier("reportField-" + kind.rawValue)
            } else {
                TextField(field.heading, text: input)
                    .font(.system(size: 14))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("reportField-" + kind.rawValue)
            }
        } else {
            let value = report.values[kind] ?? ""
            Text(verbatim: value.isEmpty ? "—" : value)
                .font(valueFont(kind, compact: compact))
                .foregroundStyle(ink(kind, empty: value.isEmpty))
                .lineSpacing(compact ? 4 : 6)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("reportValue-" + kind.rawValue)
        }
    }

    private func ink(_ kind: ReportTemplate.Kind, empty: Bool) -> Color {
        if empty || kind == .date || kind == .source { return .secondary }
        return kind == .department ? MacTheme.accent : .primary
    }

    private func comparisonTable(_ reports: [MacReportColumn], _ fields: [ReportTemplate.Field]) -> some View {
        let labelWidth: CGFloat = 92
        let cellWidth = max(150, floor((width - labelWidth) / CGFloat(max(1, reports.count))))
        return ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                tableRow("报告", width: labelWidth, header: true) {
                    ForEach(reports) { report in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: report.heading)
                                .font(.system(size: 16, weight: .medium, design: .serif))
                                .foregroundStyle(MacTheme.accent)
                            Text(verbatim: report.context)
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10).frame(width: cellWidth, alignment: .leading)
                    }
                }
                ForEach(fields) { field in
                    Divider()
                    tableRow(field.heading, width: labelWidth, header: false) {
                        ForEach(reports) { report in
                            cell(report, field, compact: true)
                                .padding(10).frame(width: cellWidth, alignment: .topLeading)
                        }
                    }
                }
                Divider()
            }
            .padding(.bottom, 12)
        }
        .coordinateSpace(name: "reportColumns")
    }

    // Reserve enough height for long, user-defined labels and pin them while the columns scroll.
    private func tableRow<Content: View>(_ label: String, width: CGFloat, header: Bool,
                                        @ViewBuilder content: () -> Content) -> some View {
        let heading = Text(verbatim: label)
            .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10).frame(width: width, alignment: .leading)
        return HStack(alignment: .top, spacing: 0) {
            heading.hidden()
            content()
        }
        .background(header ? MacTheme.accent.opacity(0.065) : Color.clear)
        .overlay(GeometryReader { geometry in
            heading
                .frame(height: geometry.size.height, alignment: .topLeading)
                .background(MacTheme.paper)
                .overlay(MacTheme.accent.opacity(header ? 0.095 : 0.035))
                .overlay(Rectangle().fill(Color.secondary.opacity(0.18)).frame(width: 1), alignment: .trailing)
                .offset(x: max(0, -geometry.frame(in: .named("reportColumns")).minX))
        }.allowsHitTesting(false))
    }
}
