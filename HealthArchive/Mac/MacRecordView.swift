import AppKit
import SwiftUI
import QuickLook
import UniformTypeIdentifiers

@MainActor
final class MacRecordDraft: ObservableObject {
    @Published var title: String
    @Published var date: Date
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
        recordID = record?.id ?? UUID()
        editing = record != nil
        title = record?.title ?? ""
        date = record?.date ?? Date()
        self.department = record?.department ?? department
        notes = record?.notes ?? ""
        attachments = record?.attachments ?? []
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
                    imports.append(item)
                    attachments.append(item)
                    if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        title = url.deletingPathExtension().lastPathComponent
                    }
                } catch {
                    if !Task.isCancelled { failures.append("\(url.lastPathComponent)　\(error.localizedDescription)") }
                }
            }
            if !failures.isEmpty && !Task.isCancelled { errorMessage = failures.joined(separator: "\n") }
            status = nil
            task = nil
        }
    }

    func waitForImports() async { await task?.value }

    func save(in store: ArchiveStore) -> HealthRecord? {
        guard canSave, let department else { return nil }
        let value = HealthRecord(id: recordID, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                 date: date, department: department,
                                 notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                                 attachments: attachments)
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
                    HStack(spacing: 24) {
                        Picker("科室", selection: $draft.department) {
                            Text("请选择科室").tag(Optional<Department>.none)
                            ForEach(Department.allCases) { item in Text(item.title).tag(Optional(item)) }
                        }
                        .accessibilityIdentifier("recordDepartment")
                        DatePicker("就诊日期", selection: $draft.date, displayedComponents: .date)
                            .datePickerStyle(.field)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("备注").font(.headline)
                        TextEditor(text: $draft.notes)
                            .frame(height: 70)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.25)))
                            .accessibilityIdentifier("recordNotes")
                    }
                    Divider()
                    HStack {
                        Text("关联文档").font(.headline)
                        Spacer()
                        Button { pickFiles() } label: {
                            Label("导入图片、PDF 或文本", systemImage: "doc.badge.plus")
                        }
                        .disabled(draft.status != nil)
                    }
                    if let progress = draft.status {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(progress).lineLimit(2)
                        }
                    }
                    ForEach($draft.attachments) { $attachment in
                        MacDraftAttachment(item: $attachment) {
                            let id = attachment.id
                            draft.attachments.removeAll { $0.id == id }
                        }
                    }
                }
                .padding(22)
            }
        }
        .frame(width: 640, height: 500)
        .interactiveDismissDisabled()
        .onDisappear { draft.discard() }
        .alert("无法完成操作", isPresented: Binding(get: { draft.errorMessage != nil }, set: { if !$0 { draft.errorMessage = nil } })) {
            Button("好") { draft.errorMessage = nil }
        } message: { Text(draft.errorMessage ?? "") }
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = DocumentService.supportedTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "导入"
        if panel.runModal() == .OK { draft.add(panel.urls) }
    }
}

private struct MacDraftAttachment: View {
    @Binding var item: ArchiveAttachment
    let remove: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(item.originalName, systemImage: "doc.text").lineLimit(1)
                Spacer()
                Button(expanded ? "收起" : (item.text.isEmpty ? "补录文字" : "校正文字")) { expanded.toggle() }
                Button(role: .destructive, action: remove) {
                    Image(systemName: "minus.circle")
                }
                .help("移除这份文档")
            }
            if expanded {
                TextEditor(text: $item.text)
                    .frame(height: 140)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.25)))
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
    @State private var previewURL: URL?
    @State private var errorMessage: String?
    @State private var showsTemplate = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Label(record.department.title, systemImage: "folder")
                    .foregroundStyle(MacTheme.accent).lineLimit(1)
                Spacer()
                Button("编辑", action: edit).accessibilityIdentifier("editRecord")
                Button { exportReport() } label: {
                    Label("导出文字", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("exportReport")
            }
            .padding(.horizontal, 26).padding(.vertical, 19)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(record.title)
                        .font(.largeTitle.weight(.semibold))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("detailTitle")
                    Text(record.date, format: .dateTime.year().month().day())
                        .foregroundStyle(.secondary)
                    if !record.notes.isEmpty {
                        Text(record.notes).textSelection(.enabled)
                    }
                    if !record.attachments.isEmpty {
                        Divider()
                        Text("原始文档").font(.headline)
                        ForEach(record.attachments) { attachment in
                            document(attachment)
                        }
                    }
                    Divider()
                    HStack {
                        Text("报告预览").font(.title3.weight(.semibold))
                        Spacer()
                        Button("调整模板") { showsTemplate = true }
                            .buttonStyle(.link)
                    }
                    FormattedReportView(record: record, profile: store.profile)
                        .accessibilityIdentifier("formattedReport")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(26)
            }
        }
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
                Text(verbatim: attachment.text).textSelection(.enabled)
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
