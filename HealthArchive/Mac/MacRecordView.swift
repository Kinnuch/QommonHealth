import AppKit
import SwiftUI
import QuickLook
import UniformTypeIdentifiers

@MainActor
final class MacRecordDraft: ObservableObject {
    @Published var title: String
    let date: Date
    @Published var notesStyles: Data?
    @Published private(set) var manualReportOrder: Bool?
    private let original: HealthRecord?
    @Published var department: Department?
    @Published var notes: String
    @Published var attachments: [ArchiveAttachment]
    @Published private(set) var status: String?
    @Published var errorMessage: String?
    let recordID: UUID
    let editing: Bool
    private let directory: URL?
    private var imports: [ArchiveAttachment] = []
    private var task: Task<Void, Never>?

    init(record: HealthRecord?, department: Department?, directory: URL? = nil) {
        self.directory = directory
        original = record
        notesStyles = record?.notesStyles
        manualReportOrder = record?.manualReportOrder
        recordID = record?.id ?? UUID()
        editing = record != nil
        title = record?.title ?? ""
        date = record?.date ?? Date()
        self.department = record?.department ?? department
        notes = record?.notes ?? ""
        attachments = ReportOrder.ordered(record?.attachments ?? [], manual: record?.manualReportOrder == true)
    }

    var canSave: Bool {
        status == nil && department != nil && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func add(_ urls: [URL]) {
        guard !urls.isEmpty, task == nil else { return }
        status = "正在导入文档…"
        task = Task {
            var failures: [String] = []
            for (index, url) in urls.enumerated() {
                guard !Task.isCancelled else { break }
                status = "正在提取文字 \(index + 1) / \(urls.count)　\(url.lastPathComponent)"
                do {
                    let item = try await DocumentService.importDocument(from: url, in: directory)
                    if Task.isCancelled {
                        try? DocumentService.remove(item, in: directory)
                        break
                    }
                    stage(item)
                } catch {
                    if !Task.isCancelled { failures.append("\(url.lastPathComponent)　\(error.localizedDescription)") }
                }
            }
            if !failures.isEmpty && !Task.isCancelled { errorMessage = failures.joined(separator: "\n") }
            status = nil
            task = nil
        }
    }

    private func stage(_ item: ArchiveAttachment) {
        imports.append(item)
        attachments.append(item)
        attachments = ReportOrder.ordered(attachments, manual: manualReportOrder == true)
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            title = (item.originalName as NSString).deletingPathExtension
        }
    }

    func move(_ source: UUID, onto target: UUID) {
        guard let start = attachments.firstIndex(where: { $0.id == source }),
              let end = attachments.firstIndex(where: { $0.id == target }), start != end else { return }
        var reordered = attachments
        reordered.insert(reordered.remove(at: start), at: end)
        attachments = reordered
        manualReportOrder = true
    }

    func move(_ id: UUID, by offset: Int) {
        guard let index = attachments.firstIndex(where: { $0.id == id }),
              attachments.indices.contains(index + offset) else { return }
        move(id, onto: attachments[index + offset].id)
    }

    func sortByDate() {
        manualReportOrder = nil
        attachments = ReportOrder.ordered(attachments, manual: false)
    }

    /// Keep an immutable UTF-8 original, just as for a text file chosen in Finder.
    func addText(_ text: String, named name: String, styles: Data? = nil) throws {
        guard task == nil else { throw CocoaError(.fileWriteUnknown) }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw CocoaError(.fileReadCorruptFile) }

        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:\\"))
        var stem = name.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.lowercased().hasSuffix(".txt") { stem.removeLast(4) }
        stem = stem.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        if stem.isEmpty { stem = "文本报告 \(attachments.count + 1)" }
        var filename = ""
        for character in stem {
            guard filename.utf8.count + String(character).utf8.count <= 240 else { break }
            filename.append(character)
        }
        if filename.isEmpty { filename = "文本报告" }

        let id = UUID()
        let item = ArchiveAttachment(id: id, originalName: filename + ".txt",
                                     storedName: id.uuidString + ".txt", text: body,
                                     textStyles: ReportTextStyles.slice(styles, from: text, matching: body))
        let destination = try ArchivePaths.fileURL(for: item.storedName, in: directory)
        do {
            try Data(text.utf8).write(to: destination, options: ArchivePaths.writeOptions)
            try FileManager.default.setAttributes(ArchivePaths.fileAttributes, ofItemAtPath: destination.path)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        stage(item)
    }

    func waitForImports() async { await task?.value }

    func save(in store: ArchiveStore) -> HealthRecord? {
        guard canSave, let department else { return nil }
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = HealthRecord(id: recordID, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                 date: date, department: department, notes: trimmedNotes,
                                 attachments: ReportOrder.ordered(attachments, manual: manualReportOrder == true),
                                 reportOverrides: original?.reportOverrides, reportHeading: original?.reportHeading,
                                 reportStyles: original?.reportStyles, manualReportOrder: manualReportOrder,
                                 notesStyles: ReportTextStyles.slice(notesStyles, from: notes, matching: trimmedNotes))
        do {
            try store.saveRecord(value)
            let saved = Set(attachments.map(\.id))
            imports.removeAll { saved.contains($0.id) }
            discard()
            return value
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func discard() {
        task?.cancel()
        for item in imports { try? DocumentService.remove(item, in: directory) }
        imports.removeAll()
    }
}

struct MacRecordEditor: View {
    @ObservedObject var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var draft: MacRecordDraft
    @State private var showingTextImport = false
    @StateObject private var drag = ReportDragState<UUID>()
    @StateObject private var formatting = ReportFormatting()
    let onSave: (HealthRecord) -> Void

    init(store: ArchiveStore, record: HealthRecord?, department: Department?, onSave: @escaping (HealthRecord) -> Void) {
        self.store = store
        _draft = StateObject(wrappedValue: MacRecordDraft(record: record, department: department, directory: store.directory))
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(draft.editing ? "编辑档案" : "新建档案").font(.title2.bold())
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    guard let record = draft.save(in: store) else { return }
                    onSave(record)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.canSave)
                .accessibilityIdentifier("saveRecord")
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    TextField("档案名称", text: $draft.title)
                        .textFieldStyle(.roundedBorder)
                        .font(.title3)
                        .accessibilityIdentifier("recordTitle")
                    Picker("科室", selection: $draft.department) {
                        Text("请选择科室").tag(Optional<Department>.none)
                        ForEach(Department.allCases) { item in Text(item.title).tag(Optional(item)) }
                    }
                    .accessibilityIdentifier("recordDepartment")
                    VStack(alignment: .leading, spacing: 8) {
                        Text("备注").font(.headline)
                        ReportFormattingBar(formatting: formatting)
                        RichReportEditor(text: $draft.notes, styles: $draft.notesStyles,
                                         formatting: formatting, identifier: "recordNotes")
                            .frame(height: 70)
                    }
                    Divider()
                    HStack {
                        Text("关联文档").font(.headline)
                        if draft.attachments.count > 1 {
                            Button("按时间排序") { draft.sortByDate() }
                                .disabled(draft.manualReportOrder != true)
                                .accessibilityIdentifier("resetBlockOrder")
                        }
                        Spacer()
                        Button {
                            let urls = MacReportFiles.pick(types: [.image, .pdf])
                            draft.add(urls)
                        } label: {
                            Label("导入图片", systemImage: "photo")
                        }
                        .help("选择一张或多张图片，也可选择 PDF 文件")
                        .accessibilityIdentifier("importImages")
                        Button { showingTextImport = true } label: {
                            Label("导入文本", systemImage: "text.alignleft")
                        }
                        .accessibilityIdentifier("importText")
                    }
                    .disabled(draft.status != nil)
                    if let progress = draft.status {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(progress).lineLimit(2)
                        }
                    }
                    ForEach($draft.attachments) { $attachment in
                        let id = attachment.id
                        MacDraftAttachment(item: $attachment, draft: draft, drag: drag) {
                            draft.attachments.removeAll { $0.id == id }
                        }
                    }
                }
                .padding(22)
            }
        }
        .frame(width: 640, height: 540)
        .interactiveDismissDisabled()
        .sheet(isPresented: $showingTextImport) {
            MacTextImportSheet(draft: draft)
        }
        .onDisappear { draft.discard() }
        .alert("无法完成操作", isPresented: Binding(get: { draft.errorMessage != nil }, set: { if !$0 { draft.errorMessage = nil } })) {
            Button("好") { draft.errorMessage = nil }
        } message: { Text(draft.errorMessage ?? "") }
    }
}

@MainActor
private enum MacReportFiles {
    static func pick(types: [UTType]) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "导入"
        return panel.runModal() == .OK ? panel.urls : []
    }
}

private struct MacTextImportSheet: View {
    @ObservedObject var draft: MacRecordDraft
    @Environment(\.dismiss) private var dismiss
    @StateObject private var formatting = ReportFormatting()
    @State private var styles: Data?
    @State private var name = ""
    @State private var text = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("导入文本", systemImage: "text.alignleft").font(.title2.weight(.semibold))
                Spacer()
                Button("从文件导入…") {
                    let urls = MacReportFiles.pick(types: [.plainText])
                    guard !urls.isEmpty else { return }
                    draft.add(urls)
                    dismiss()
                }
                .disabled(!name.isEmpty || !text.isEmpty)
                .help("输入框为空时可从磁盘选择一个或多个文本文件")
                .accessibilityIdentifier("importTextFiles")
            }
            TextField("报告名称（选填）", text: $name)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("textImportTitle")
            VStack(alignment: .leading, spacing: 8) {
                Text("粘贴或输入报告内容").font(.headline)
                ReportFormattingBar(formatting: formatting)
                RichReportEditor(text: $text, styles: $styles, formatting: formatting,
                                 identifier: "textImportBody")
                    .frame(minHeight: 180)
            }
            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("cancelTextImport")
                Button("添加文本") {
                    do {
                        try draft.addText(text, named: name, styles: styles)
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("confirmTextImport")
            }
        }
        .padding(22)
        .frame(width: 550, height: 420)
        .interactiveDismissDisabled()
    }
}

private struct MacDraftAttachment: View {
    @Binding var item: ArchiveAttachment
    @ObservedObject var draft: MacRecordDraft
    let drag: ReportDragState<UUID>
    let remove: () -> Void
    @StateObject private var formatting = ReportFormatting()
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ReportReorderHandle(id: item.id, drag: drag, move: draft.move(_:onto:)) {
                    HStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                        Text(verbatim: item.reportHeading ?? item.originalName).lineLimit(1)
                            .accessibilityIdentifier("blockHeading")
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 28)
                }
                .help("拖动以调整文档顺序")
                if draft.attachments.count > 1 {
                    Button { draft.move(item.id, by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(draft.attachments.first?.id == item.id)
                        .accessibilityIdentifier("moveBlockUp").help("上移")
                    Button { draft.move(item.id, by: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(draft.attachments.last?.id == item.id)
                        .accessibilityIdentifier("moveBlockDown").help("下移")
                }
                Button(expanded ? "收起" : (item.text.isEmpty ? "补录文字" : "校正文字")) { expanded.toggle() }
                Button(role: .destructive, action: remove) {
                    Image(systemName: "minus.circle")
                }
                .help("移除这份文档")
            }
            if expanded {
                ReportFormattingBar(formatting: formatting)
                RichReportEditor(text: $item.text, styles: $item.textStyles, formatting: formatting,
                                 identifier: "documentText")
                    .frame(height: 140)
            }
            Divider()
        }
    }
}

enum MacExport {
    static func saveReport(_ record: HealthRecord, profile: ArchiveProfile?, to url: URL) throws {
        let text = ReportTemplate.current.render(record: record, profile: profile)
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    static func saveOriginal(_ item: ArchiveAttachment, to url: URL, directory: URL? = nil) throws {
        let source = try DocumentService.originalURL(for: item, in: directory)
        try Data(contentsOf: source, options: .mappedIfSafe).write(to: url, options: .atomic)
    }
}

struct MacRecordDetail: View {
    @ObservedObject var store: ArchiveStore
    let record: HealthRecord
    let edit: () -> Void
    var editingChanged: (Bool) -> Void = { _ in }
    @State private var previewURL: URL?
    @State private var errorMessage: String?
    @State private var showsTemplate = false
    @State private var editingReport = false
    @State private var originalsExpanded = false
    @StateObject private var formatting = ReportFormatting()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Label(record.department.title, systemImage: "folder")
                    .foregroundStyle(MacTheme.accent).lineLimit(1)
                Spacer()
                Button("编辑档案", action: edit).accessibilityIdentifier("editRecord")
                Button { exportReport() } label: {
                    Label("导出文字", systemImage: "square.and.arrow.up")
                }
                .help("按模板导出当前档案的全部报告")
                .accessibilityIdentifier("exportReport")
            }
            .disabled(editingReport)
            .padding(.horizontal, 24).padding(.vertical, 17)
            Divider()
            if editingReport {
                ReportFormattingBar(formatting: formatting)
                    .padding(.horizontal, 24).padding(.vertical, 8)
                Divider()
            }
            GeometryReader { bounds in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(verbatim: record.title)
                                .font(.system(size: 28, weight: .medium, design: .serif))
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                                .accessibilityIdentifier("detailTitle")
                            HStack(spacing: 14) {
                                Text(record.date, format: .dateTime.year().month().day())
                                if !record.attachments.isEmpty {
                                    Label("\(record.attachments.count) 份报告", systemImage: "paperclip")
                                }
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        }
                        MacReportPane(store: store, record: record, editing: $editingReport,
                                      showsTemplate: $showsTemplate, width: max(0, bounds.size.width - 64),
                                      formatting: formatting)
                        if !record.attachments.isEmpty {
                            Divider()
                            DisclosureGroup("原始文档", isExpanded: $originalsExpanded) {
                                VStack(alignment: .leading, spacing: 16) {
                                    ForEach(record.attachments) { attachment in document(attachment) }
                                }
                                .padding(.vertical, 10)
                            }
                            .disabled(editingReport)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
                }
            }
        }
        .onChange(of: editingReport) { active in
            if !active { formatting.stopBrush() }
            editingChanged(active)
        }
        .onDisappear { if editingReport { editingChanged(false) } }
        .quickLookPreview($previewURL)
        .sheet(isPresented: $showsTemplate) { ReportTemplateEditor() }
        .alert("文档操作失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func document(_ attachment: ArchiveAttachment) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    do { previewURL = try DocumentService.originalURL(for: attachment, in: store.directory) }
                    catch { errorMessage = error.localizedDescription }
                } label: {
                    Label(attachment.originalName, systemImage: "doc.text").lineLimit(1)
                }
                .buttonStyle(.link)
                Spacer()
                Button("导出原件") { exportOriginal(attachment) }
            }
            DisclosureGroup(attachment.text.isEmpty ? "未识别到文字，可编辑补录" : "查看识别文字") {
                RichReportText(text: attachment.text, styles: attachment.textStyles)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func exportReport() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = record.title.replacingOccurrences(of: "/", with: "-") + ".txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try MacExport.saveReport(record, profile: store.profile, to: url) }
        catch { errorMessage = error.localizedDescription }
    }

    private func exportOriginal(_ attachment: ArchiveAttachment) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (attachment.originalName as NSString).lastPathComponent
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try MacExport.saveOriginal(attachment, to: url, directory: store.directory) }
        catch { errorMessage = error.localizedDescription }
    }
}
