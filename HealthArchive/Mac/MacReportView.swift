import SwiftUI

struct MacReportColumn: Identifiable {
    typealias ID = ReportKey
    let id: ID
    let heading: String
    let defaultHeading: String
    let context: String
    let values: [ReportTemplate.Kind: String]
    let styles: [String: Data]

    static func make(records: [HealthRecord], profile: ArchiveProfile?, template: ReportTemplate) -> [Self] {
        records.flatMap { record in
            let sources: [ArchiveAttachment?] = record.attachments.isEmpty ? [nil] : record.attachments.map { $0 }
            return sources.map { item in
                let day = item.map { ReportOrder.date(for: $0) } ?? ReportOrder.date(for: record)
                let date = (day ?? record.date).formatted(Date.FormatStyle(date: .numeric, time: .omitted)
                    .locale(Locale(identifier: "zh_CN")))
                let name = item.map { ($0.originalName as NSString).deletingPathExtension } ?? record.title
                let heading = (item == nil ? record.reportHeading : item?.reportHeading) ?? name
                let caption = heading == record.title ? date : record.title + " · " + date
                let values = template.values(record: record, profile: profile, attachment: item)
                var styles = (item == nil ? record.reportStyles : item?.reportStyles) ?? [:]
                if styles["notes"] == nil, values[.notes] == record.notes {
                    styles["notes"] = record.notesStyles
                }
                if let item, let source = item.textStyles, styles["findings"] == nil,
                   let content = values[.findings], !content.isEmpty {
                    styles["findings"] = ReportTextStyles.slice(source, from: item.text, matching: content)
                }
                return Self(id: ID(recordID: record.id, attachmentID: item?.id),
                            heading: heading, defaultHeading: name, context: caption,
                            values: values, styles: styles)
            }
        }
    }
}

extension ReportTextStyles {
    // Template extraction can strip labels. Preserve styles only for the exact matching text.
    static func slice(_ data: Data?, from source: String, matching text: String) -> Data? {
        guard let data, !text.isEmpty else { return nil }
        if text == source { return data }
        let range = (source as NSString).range(of: text, options: .backwards)
        guard range.location != NSNotFound else { return nil }
        return encode(attributed(source, styles: data).attributedSubstring(from: range))
    }
}

struct MacReportEdits {
    typealias Fields = [ReportTemplate.Kind: String]
    private var changes: [ReportKey: Fields] = [:]
    private var headings: [ReportKey: String] = [:]
    private var formats: [ReportKey: [String: Data]] = [:]

    func value(_ kind: ReportTemplate.Kind, in column: MacReportColumn) -> String {
        changes[column.id]?[kind] ?? column.values[kind] ?? ""
    }

    mutating func set(_ value: String, for kind: ReportTemplate.Kind, in column: MacReportColumn) {
        changes[column.id, default: [:]][kind] = value
    }

    func heading(in column: MacReportColumn) -> String {
        headings[column.id] ?? column.heading
    }

    mutating func rename(_ title: String, in column: MacReportColumn) {
        headings[column.id] = title
    }

    func style(_ kind: ReportTemplate.Kind, in column: MacReportColumn) -> Data? {
        let value = formats[column.id]?[kind.rawValue] ?? column.styles[kind.rawValue]
        return value?.isEmpty == true ? nil : value
    }

    mutating func setStyle(_ style: Data?, for kind: ReportTemplate.Kind, in column: MacReportColumn) {
        // Empty data explicitly removes a previously inherited style.
        formats[column.id, default: [:]][kind.rawValue] = style ?? Data()
    }

    @MainActor
    func save(to store: ArchiveStore, template: ReportTemplate) throws {
        var records: [UUID: HealthRecord] = [:]
        let changed = Set(changes.keys).union(headings.keys).union(formats.keys)
        for id in changed {
            guard var record = records[id.recordID] ?? store.records.first(where: { $0.id == id.recordID }) else {
                throw CocoaError(.fileNoSuchFile)
            }
            try template.apply(changes[id] ?? [:], to: &record, profile: store.profile, attachmentID: id.attachmentID)
            func update(_ title: inout String?, _ styles: inout [String: Data]?) {
                if let name = headings[id]?.trimmingCharacters(in: .whitespacesAndNewlines) {
                    title = name.isEmpty ? nil : name
                }
                if let edits = formats[id] {
                    var fields = styles ?? [:]
                    for (key, data) in edits { fields[key] = data }
                    styles = fields
                }
            }
            if let attachmentID = id.attachmentID {
                guard let index = record.attachments.firstIndex(where: { $0.id == attachmentID }) else {
                    throw ArchiveError.changedReport
                }
                var document = record.attachments[index]
                update(&document.reportHeading, &document.reportStyles)
                record.attachments[index] = document
            } else {
                update(&record.reportHeading, &record.reportStyles)
            }
            records[record.id] = record
        }
        if !records.isEmpty { try store.saveReportEdits(Array(records.values)) }
    }
}

/// All drag hit testing stays inside one report area. No private data goes on the pasteboard.
final class ReportDragState<ID: Hashable>: ObservableObject {
    var frames: [ID: CGRect] = [:]
    @Published var target: ID?

    func hit(at point: CGPoint) -> ID? {
        frames.first { $0.value.contains(point) }?.key
    }
}

struct ReportReorderHandle<ID: Hashable, Content: View>: View {
    let id: ID
    @ObservedObject var drag: ReportDragState<ID>
    let move: (ID, ID) -> Void
    @ViewBuilder let content: () -> Content
    @GestureState private var active = false

    var body: some View {
        content()
            .contentShape(Rectangle())
            .background(drag.target == id ? MacTheme.accent.opacity(0.18) : Color.clear)
            .background(GeometryReader { proxy in
                let bounds = proxy.frame(in: .global)
                Color.clear
                    .onAppear { drag.frames[id] = bounds }
                    .onChange(of: bounds) { drag.frames[id] = $0 }
                    .onDisappear { drag.frames[id] = nil }
            })
            .opacity(active ? 0.55 : 1)
            .highPriorityGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .updating($active) { _, active, _ in active = true }
                    .onChanged { gesture in
                        let hit = drag.hit(at: gesture.location)
                        let next = hit == id ? nil : hit
                        if next != drag.target { drag.target = next }
                    }
                    .onEnded { gesture in
                        drag.target = nil
                        if let hit = drag.hit(at: gesture.location), hit != id {
                            move(id, hit)
                        }
                    }
            )
            .onChange(of: active) { if !$0 { drag.target = nil } }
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
    let formatting: ReportFormatting
    @StateObject private var drag = ReportDragState<ReportKey>()
    @State private var editedLabels: [ReportTemplate.Kind: String] = [:]
    @AppStorage("QommonHealth.comparisonCorner") private var corner = "报告"
    @State private var editedCorner = ""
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
        let columns = MacReportColumn.make(records: displayedRecords, profile: store.profile, template: layout)
        let byID = Dictionary(uniqueKeysWithValues: columns.map { ($0.id, $0) })
        let reports = store.reportOrder(for: displayedRecords).compactMap { byID[$0] }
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
                            try saveChanges(layout)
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
                    Button {
                        editedCorner = corner
                        editing = true
                    } label: {
                        Label("编辑报告", systemImage: "pencil")
                    }
                    .accessibilityIdentifier("editReport")
                }
            }
            if mode == .table {
                if !editing {
                    HStack(spacing: 10) {
                        Text("\(reports.count) 份报告").font(.subheadline).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        if reports.count > 1 {
                            Button("按时间排序") {
                                do { try store.resetReportOrder(for: displayedRecords) }
                                catch { saveFailure = error.localizedDescription }
                            }
                            .disabled(!store.hasManualReportOrder(for: displayedRecords))
                            .help("按报告日期从早到晚排列，未注明日期的放在最后")
                            .accessibilityIdentifier("resetColumnOrder")
                        }
                        if store.records.count > 1 { comparisonMenu }
                    }
                }
                comparisonTable(reports, layout.visibleFields)
            } else {
                ForEach(reports) { report in
                    if report.id != reports.first?.id {
                        Divider().padding(.vertical, 5)
                    }
                    if editing || reports.count > 1 || report.heading != report.defaultHeading {
                        editableHeading(report, compact: false)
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
        editedLabels.removeAll()
    }

    private func saveChanges(_ layout: ReportTemplate) throws {
        var next = layout
        for index in next.fields.indices {
            if let text = editedLabels[next.fields[index].id] {
                next.fields[index].label = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let encoded = try JSONEncoder().encode(next)
        try edits.save(to: store, template: layout)
        if next != layout { savedTemplate = encoded }
        let label = editedCorner.trimmingCharacters(in: .whitespacesAndNewlines)
        corner = label.isEmpty ? "报告" : label
    }

    private func moveColumn(_ source: ReportKey, to target: ReportKey) {
        var keys = store.reportOrder(for: displayedRecords)
        guard let from = keys.firstIndex(of: source), let destination = keys.firstIndex(of: target),
              from != destination else { return }
        keys.insert(keys.remove(at: from), at: destination)
        do { try store.saveReportOrder(keys) }
        catch { saveFailure = error.localizedDescription }
    }

    @ViewBuilder
    private func editableHeading(_ report: MacReportColumn, compact: Bool) -> some View {
        if editing {
            TextField(report.defaultHeading, text: Binding(
                get: { edits.heading(in: report) },
                set: { edits.rename($0, in: report) }
            ))
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("reportColumnTitle")
        } else {
            Text(verbatim: report.heading)
                .font(.system(size: compact ? 16 : 18, weight: .semibold, design: .serif))
                .foregroundStyle(MacTheme.accent)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("columnTitle")
        }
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
            let style = Binding<Data?>(
                get: { edits.style(kind, in: report) },
                set: { edits.setStyle($0, for: kind, in: report) }
            )
            let height: CGFloat = kind == .findings ? 132 : (kind == .notes ? 78 : 40)
            RichReportEditor(text: input, styles: style, formatting: formatting,
                             identifier: "reportField-" + kind.rawValue)
                .frame(minWidth: 30, maxWidth: .infinity, minHeight: height, maxHeight: height)
                .accessibilityLabel(field.heading)
        } else {
            let value = report.values[kind] ?? ""
            RichReportText(text: value.isEmpty ? "—" : value, styles: report.styles[kind.rawValue],
                           baseFont: valueFont(kind, compact: compact), baseColor: ink(kind, empty: value.isEmpty))
                .lineSpacing(compact ? 4 : 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("reportValue-" + kind.rawValue)
        }
    }

    private func ink(_ kind: ReportTemplate.Kind, empty: Bool) -> Color {
        if empty || kind == .date || kind == .source { return .secondary }
        return kind == .department ? MacTheme.accent : .primary
    }

    private func comparisonTable(_ reports: [MacReportColumn], _ fields: [ReportTemplate.Field]) -> some View {
        let labelWidth: CGFloat = editing ? 110 : 92
        let cellWidth = max(150, floor((width - labelWidth) / CGFloat(max(1, reports.count))))
        return ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                tableRow(corner, field: nil, width: labelWidth, header: true) {
                    ForEach(reports) { report in
                        if editing || reports.count < 2 {
                            columnHeader(report, width: cellWidth, draggable: false)
                        } else {
                            ReportReorderHandle(id: report.id, drag: drag, move: moveColumn) {
                                columnHeader(report, width: cellWidth, draggable: true)
                            }
                            .help("拖动表头调整报告顺序")
                        }
                    }
                }
                ForEach(fields) { field in
                    Divider()
                    tableRow(field.heading, field: field, width: labelWidth, header: false) {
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

    private func columnHeader(_ report: MacReportColumn, width: CGFloat, draggable: Bool) -> some View {
        HStack(alignment: .center, spacing: 5) {
            if draggable {
                Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 5) {
                editableHeading(report, compact: true)
                Text(verbatim: report.context)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(10).frame(width: width, alignment: .leading)
    }

    @ViewBuilder
    private func labelCell(_ label: String, field: ReportTemplate.Field?) -> some View {
        if editing {
            if let field {
                TextField(field.id.title, text: Binding(
                    get: { editedLabels[field.id] ?? field.heading },
                    set: { editedLabels[field.id] = $0 }
                ))
                .help("修改模板中的字段标题，对所有报告生效")
                .accessibilityIdentifier("rowTitle-" + field.id.rawValue)
            } else {
                TextField("报告", text: $editedCorner).accessibilityIdentifier("tableCornerTitle")
            }
        } else {
            Text(verbatim: label)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // Reserve enough height for long, user-defined labels and pin them while the columns scroll.
    private func tableRow<Content: View>(_ label: String, field: ReportTemplate.Field?, width: CGFloat, header: Bool,
                                        @ViewBuilder content: () -> Content) -> some View {
        let heading = labelCell(label, field: field)
            .padding(10).frame(width: width, alignment: .leading)
        return HStack(alignment: .top, spacing: 0) {
            heading.hidden().accessibilityHidden(true)
            content()
        }
        .background(header ? MacTheme.accent.opacity(0.065) : Color.clear)
        .overlay(GeometryReader { geometry in
            heading
                .frame(height: geometry.size.height, alignment: .topLeading)
                .background(MacTheme.paper)
                .overlay(MacTheme.accent.opacity(header ? 0.095 : 0.035).allowsHitTesting(false))
                .overlay(Rectangle().fill(Color.secondary.opacity(0.18)).frame(width: 1), alignment: .trailing)
                .offset(x: max(0, -geometry.frame(in: .named("reportColumns")).minX))
        })
    }
}
