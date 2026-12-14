import CoreTransferable
import ImageIO
import PhotosUI
import QuickLook
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private extension Date {
    var recordDateLabel: String {
        formatted(Date.FormatStyle(date: .long, time: .omitted).locale(Locale(identifier: "zh_CN")))
    }
}

private struct RecordSectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ArchiveTheme.secondaryInk)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct RecordRule: View {
    var body: some View {
        Rectangle()
            .fill(ArchiveTheme.rule)
            .frame(height: 1 / UIScreen.main.scale)
            .accessibilityHidden(true)
    }
}

struct RecordEditorView: View {
    @ObservedObject var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    private let recordID: UUID
    private let isEditing: Bool
    private let original: HealthRecord?

    @State private var title: String
    @State private var date: Date
    @State private var department: Department?
    @State private var notes: String
    @State private var attachments: [ArchiveAttachment]
    @StateObject private var pendingImports = PendingRecordImports()
    @State private var showingImporter = false
    @State private var showsPhotoLibrary = false
    @State private var importTask: Task<Void, Never>?
    @State private var importStatus: String?
    @State private var errorMessage: String?

    init(store: ArchiveStore, record: HealthRecord? = nil) {
        self.store = store
        recordID = record?.id ?? UUID()
        isEditing = record != nil
        original = record
        _title = State(initialValue: record?.title ?? "")
        _date = State(initialValue: record?.date ?? Date())
        _department = State(initialValue: record?.department)
        _notes = State(initialValue: record?.notes ?? "")
        _attachments = State(initialValue: record?.attachments ?? [])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    RecordSectionLabel(text: "档案名称")
                    Group {
                        if #available(iOS 16.0, macCatalyst 16.0, *) {
                            TextField("例如：年度体检报告", text: $title, axis: .vertical)
                                .lineLimit(1...3)
                        } else {
                            TextField("例如：年度体检报告", text: $title)
                        }
                    }
                    .font(.title2.weight(.semibold))
                    .accessibilityLabel("档案名称")
                    .accessibilityIdentifier("recordTitleInput")
                }

                VStack(alignment: .leading, spacing: 0) {
                    RecordRule()
                    Menu {
                        Picker("就诊科室", selection: $department) {
                            Text("请选择").tag(nil as Department?)
                            ForEach(Department.allCases) { item in
                                Text(item.title).tag(Optional(item))
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        HStack(spacing: 10) {
                            Label("就诊科室", systemImage: "cross.case")
                            Spacer()
                            Text(department?.title ?? "请选择")
                                .foregroundStyle(department == nil ? ArchiveTheme.secondaryInk : ArchiveTheme.accent)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ArchiveTheme.secondaryInk)
                        }
                        .frame(minHeight: 54)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("recordDepartment")
                    RecordRule()
                    DatePicker(selection: $date, displayedComponents: .date) {
                        Label("档案日期", systemImage: "calendar")
                    }
                    .datePickerStyle(.compact)
                    .frame(minHeight: 54)
                    RecordRule()
                }

                VStack(alignment: .leading, spacing: 12) {
                    RecordSectionLabel(text: "备注")
                    Group {
                        if #available(iOS 16.0, macCatalyst 16.0, *) {
                            TextField("添加就诊或检查备注（选填）", text: $notes, axis: .vertical)
                                .lineLimit(2...8)
                        } else {
                            TextEditor(text: $notes).frame(minHeight: 86)
                        }
                    }
                    .accessibilityLabel("档案备注")
                }

                VStack(alignment: .leading, spacing: 12) {
                    RecordSectionLabel(text: "关联文档")
                    ForEach($attachments) { $attachment in
                        EditorAttachmentRow(attachment: $attachment) {
                            let id = attachment.id
                            attachments.removeAll { $0.id == id }
                        }
                        RecordRule()
                    }
                    if let importStatus {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(importStatus)
                                .font(.subheadline)
                                .foregroundStyle(ArchiveTheme.secondaryInk)
                        }
                        .frame(minHeight: 44)
                        .accessibilityElement(children: .combine)
                    } else {
                        ArchiveAdaptiveRow(spacing: 24) { importButtons }
                        Text("支持图片、PDF 和纯文本。导入后会保留原件和文字记录。")
                            .font(.footnote)
                            .foregroundStyle(ArchiveTheme.secondaryInk)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(ArchiveTheme.ink)
        .tint(ArchiveTheme.accent)
        .background(ArchiveTheme.paper.ignoresSafeArea())
        .navigationTitle(isEditing ? "编辑档案" : "新建档案")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") {
                    importTask?.cancel()
                    pendingImports.discard()
                    dismiss()
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", action: save)
                    .font(.body.weight(.semibold))
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || department == nil || importTask != nil)
            }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: DocumentService.supportedTypes, allowsMultipleSelection: true) { result in
            switch result {
            case let .success(urls):
                importDocuments(urls.map(RecordImportSource.file))
            case let .failure(error):
                if (error as NSError).code != NSUserCancelledError {
                    errorMessage = error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $showsPhotoLibrary) {
            LegacyPhotoPicker(selected: importDocuments)
        }
        .alert("档案处理提示", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .onDisappear {
            importTask?.cancel()
        }
    }

    @ViewBuilder
    private var importButtons: some View {
        Button {
            showingImporter = true
        } label: {
            Label("从文件导入", systemImage: "folder")
                .frame(minHeight: 44)
        }
        if #available(iOS 16.0, macCatalyst 16.0, *) {
            PhotoImportButton(selected: importDocuments)
        } else {
            Button { showsPhotoLibrary = true } label: {
                Label("从照片导入", systemImage: "photo")
                    .frame(minHeight: 44)
            }
        }
    }

    private func importDocuments(_ sources: [RecordImportSource]) {
        guard importTask == nil, !sources.isEmpty else { return }
        importTask = Task { @MainActor in
            var failures: [String] = []
            for (index, source) in sources.enumerated() {
                guard !Task.isCancelled else { break }
                var sourceName = "照片 \(index + 1)"
                do {
                    var photo: RecordPhotoFile?
                    defer { photo?.discard() }
                    let url: URL
                    switch source {
                    case let .file(fileURL):
                        url = fileURL
                    case let .photo(loadPhoto):
                        importStatus = "正在读取照片（\(index + 1)/\(sources.count)）"
                        let transferred = try await loadPhoto()
                        photo = transferred
                        url = transferred.url
                    }
                    try Task.checkCancellation()
                    sourceName = url.lastPathComponent
                    importStatus = "正在提取文字（\(index + 1)/\(sources.count)）\n\(sourceName)"
                    let attachment = try await DocumentService.importDocument(from: url)
                    guard !Task.isCancelled else {
                        try? DocumentService.remove(attachment)
                        break
                    }
                    pendingImports.documents.append(attachment)
                    attachments.append(attachment)
                    if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        title = url.deletingPathExtension().lastPathComponent
                    }
                } catch {
                    if !Task.isCancelled {
                        failures.append("\(sourceName)：\(error.localizedDescription)")
                    }
                }
            }
            importStatus = nil
            importTask = nil
            if !Task.isCancelled && !failures.isEmpty {
                errorMessage = failures.joined(separator: "\n\n")
            }
        }
    }

    private func save() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, let department, importTask == nil else { return }
        let record = HealthRecord(id: recordID, title: cleanTitle, date: date, department: department,
                                  notes: notes.trimmingCharacters(in: .whitespacesAndNewlines), attachments: attachments,
                                  reportOverrides: original?.reportOverrides, reportHeading: original?.reportHeading,
                                  reportStyles: original?.reportStyles, manualReportOrder: original?.manualReportOrder,
                                  notesStyles: original?.notesStyles)
        do {
            try store.saveRecord(record)
            let savedIDs = Set(attachments.map(\.id))
            pendingImports.discard(keeping: savedIDs)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

}

private final class PendingRecordImports: ObservableObject {
    var documents: [ArchiveAttachment] = []

    func discard(keeping savedIDs: Set<UUID> = []) {
        for attachment in documents where !savedIDs.contains(attachment.id) {
            try? DocumentService.remove(attachment)
        }
        documents.removeAll()
    }

    deinit { discard() }
}

private enum RecordImportSource {
    case file(URL)
    case photo(() async throws -> RecordPhotoFile)
}

private final class RecordPhotoFile {
    let url: URL

    init(url: URL) { self.url = url }

    func discard() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    deinit { discard() }
}

@available(iOS 16.0, macCatalyst 16.0, *)
extension RecordPhotoFile: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try RecordPhotoFile.copying(received.file)
        }
    }
}

@available(iOS 16.0, macCatalyst 16.0, *)
private struct PhotoImportButton: View {
    let selected: ([RecordImportSource]) -> Void
    @State private var photos: [PhotosPickerItem] = []

    var body: some View {
        PhotosPicker(selection: $photos, maxSelectionCount: nil, matching: .images, preferredItemEncoding: .current) {
            Label("从照片导入", systemImage: "photo")
                .frame(minHeight: 44)
        }
        .onChange(of: photos) { items in
            guard !items.isEmpty else { return }
            photos = []
            selected(items.map { item in
                .photo {
                    guard let file = try await item.loadTransferable(type: RecordPhotoFile.self) else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    return file
                }
            })
        }
    }
}

private extension RecordPhotoFile {
    // The provider's URL expires as soon as its completion handler returns.
    static func copying(_ input: URL) throws -> RecordPhotoFile {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: ArchivePaths.directoryAttributes)
        do {
            var name = input.lastPathComponent
            if UTType(filenameExtension: input.pathExtension)?.conforms(to: .image) != true {
                guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
                      let type = CGImageSourceGetType(source),
                      let ext = UTType(type as String)?.preferredFilenameExtension else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                name = "照片." + ext
            }
            let destination = folder.appendingPathComponent(name)
            try FileManager.default.copyItem(at: input, to: destination)
            return RecordPhotoFile(url: destination)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}

private struct LegacyPhotoPicker: UIViewControllerRepresentable {
    let selected: ([RecordImportSource]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        Coordinator { sources in
            dismiss()
            selected(sources)
        }
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 0
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let finish: ([RecordImportSource]) -> Void

        init(finish: @escaping ([RecordImportSource]) -> Void) {
            self.finish = finish
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            let sources = results.map { result in
                RecordImportSource.photo { try await Self.loadImage(from: result.itemProvider) }
            }
            finish(sources)
        }

        private static func loadImage(from provider: NSItemProvider) async throws -> RecordPhotoFile {
            try Task.checkCancellation()
            let type = provider.registeredTypeIdentifiers.first {
                UTType($0)?.conforms(to: .image) == true
            } ?? UTType.image.identifier
            return try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                    continuation.resume(with: Result {
                        if let error { throw error }
                        guard let url else { throw CocoaError(.fileReadUnknown) }
                        return try RecordPhotoFile.copying(url)
                    })
                }
            }
        }
    }
}

private struct EditorAttachmentRow: View {
    @Binding var attachment: ArchiveAttachment
    let remove: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text")
                    .foregroundStyle(ArchiveTheme.accent)
                Button {
                    expanded.toggle()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(attachment.originalName)
                            .font(.body.weight(.medium))
                            .lineLimit(2)
                        Text(expanded ? "收起文字" : (attachment.text.isEmpty ? "未识别到文字，轻点补录" : "查看或校正文字"))
                            .font(.footnote)
                            .foregroundStyle(ArchiveTheme.secondaryInk)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button(role: .destructive, action: remove) {
                    Image(systemName: "minus.circle")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("移除\(attachment.originalName)")
            }
            if expanded {
                Group {
                    if #available(iOS 16.0, macCatalyst 16.0, *) {
                        TextEditor(text: $attachment.text).scrollContentBackground(.hidden)
                    } else {
                        TextEditor(text: $attachment.text)
                    }
                }
                .font(.body)
                .frame(minHeight: 150)
                .accessibilityLabel("文档文字")
            }
        }
    }
}

struct RecordDetailView: View {
    let recordID: UUID
    @ObservedObject var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var readingDocument: ArchiveAttachment?
    @State private var previewURL: URL?
    @State private var isExporting = false
    @State private var exportFile: RecordExportFile?
    @State private var exportType: UTType = .plainText
    @State private var exportName = ""
    @State private var errorMessage: String?

    private var record: HealthRecord? {
        store.records.first { $0.id == recordID }
    }

    var body: some View {
        Group {
            if let record {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(record.department.title, systemImage: record.department.symbol)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(ArchiveTheme.accent)
                            Text(record.title)
                                .font(.largeTitle.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                            Label(record.date.recordDateLabel, systemImage: "calendar")
                                .font(.subheadline)
                                .foregroundStyle(ArchiveTheme.secondaryInk)
                        }
                        RecordRule()
                        if !record.notes.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                RecordSectionLabel(text: "备注")
                                Text(record.notes)
                                    .textSelection(.enabled)
                            }
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            RecordSectionLabel(text: "关联文档（\(record.attachments.count)）")
                            if record.attachments.isEmpty {
                                Text("尚未导入文档")
                                    .font(.subheadline)
                                    .foregroundStyle(ArchiveTheme.secondaryInk)
                            } else {
                                ForEach(record.attachments) { attachment in
                                    attachmentRow(attachment)
                                    RecordRule()
                                }
                            }
                        }
                        RecordSectionLabel(text: "报告预览")
                        FormattedReportView(record: record, profile: store.profile)
                        Button {
                            exportFile = .text(ReportTemplate.current.render(record: record, profile: store.profile))
                            exportName = safeFilename(record.title) + ".txt"
                            exportType = .plainText
                            isExporting = true
                        } label: {
                            Label("导出文字记录", systemImage: "square.and.arrow.up")
                                .font(.body.weight(.medium))
                                .frame(minHeight: 44)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            } else {
                Label("找不到这份档案", systemImage: "folder").font(.headline)
            }
        }
        .navigationTitle("档案详情")
        .navigationBarTitleDisplayMode(.inline)
        .foregroundStyle(ArchiveTheme.ink)
        .tint(ArchiveTheme.accent)
        .background(ArchiveTheme.paper.ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
            ToolbarItem(placement: .primaryAction) {
                if record != nil {
                    Button("编辑") { isEditing = true }
                }
            }
        }
        .sheet(isPresented: $isEditing) {
            if let record {
                ArchiveNavigation { RecordEditorView(store: store, record: record) }
            }
        }
        .sheet(item: $readingDocument) { attachment in
            ArchiveNavigation { RecordTextView(document: attachment) }
        }
        .quickLookPreview($previewURL)
        .fileExporter(isPresented: $isExporting, document: exportFile, contentType: exportType, defaultFilename: exportName) { result in
            exportFile = nil
            if case let .failure(error) = result, (error as NSError).code != NSUserCancelledError {
                errorMessage = error.localizedDescription
            }
        }
        .alert("无法打开文档", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func attachmentRow(_ attachment: ArchiveAttachment) -> some View {
        HStack(spacing: 12) {
            Button {
                readingDocument = attachment
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "doc.text")
                        .font(.title3)
                        .foregroundStyle(ArchiveTheme.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(attachment.originalName)
                            .lineLimit(2)
                        Text(attachment.text.isEmpty ? "未识别到文字，可编辑补录" : "查看文字记录")
                            .font(.footnote)
                            .foregroundStyle(ArchiveTheme.secondaryInk)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                Button {
                    do {
                        previewURL = try DocumentService.originalURL(for: attachment)
                    } catch { errorMessage = error.localizedDescription }
                } label: {
                    Label("查看原件", systemImage: "eye")
                }
                Button {
                    do {
                        let url = try DocumentService.originalURL(for: attachment)
                        exportName = safeFilename(attachment.originalName)
                        exportFile = .original(url, name: exportName)
                        exportType = UTType(filenameExtension: url.pathExtension) ?? .data
                        isExporting = true
                    } catch { errorMessage = error.localizedDescription }
                } label: {
                    Label("导出原件", systemImage: "square.and.arrow.up")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("\(attachment.originalName)的原件操作")
        }
    }

    private func safeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-")
        return cleaned.isEmpty ? "健康档案" : cleaned
    }
}

private struct RecordTextView: View {
    let document: ArchiveAttachment
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(document.originalName)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                RecordRule()
                Text(document.text.isEmpty ? "未识别到文字。可在「编辑档案」中手动补录。" : document.text)
                    .textSelection(.enabled)
                    .lineSpacing(5)
            }
            .padding(24)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(ArchiveTheme.ink)
        .background(ArchiveTheme.paper.ignoresSafeArea())
        .navigationTitle("文字记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
        }
    }
}

private enum RecordExportFile: FileDocument {
    case text(String)
    case original(URL, name: String)

    static var readableContentTypes: [UTType] { [.plainText] }

    static var writableContentTypes: [UTType] {
        let imageTypes = CGImageSourceCopyTypeIdentifiers() as? [String] ?? []
        return [.data, .plainText, .pdf] + imageTypes.compactMap { UTType($0) }
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self = .text(text)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        switch self {
        case let .text(text):
            return FileWrapper(regularFileWithContents: Data(text.utf8))
        case let .original(url, name):
            let wrapper = try FileWrapper(url: url, options: [])
            wrapper.preferredFilename = name
            return wrapper
        }
    }
}
