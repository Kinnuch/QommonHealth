import SwiftUI
import AppKit

@main
struct QommonHealthMacApp: App {
    @StateObject private var store: ArchiveStore
    @StateObject private var updater = MacUpdater()
    @StateObject private var selection = MacSelection()

    init() {
        #if DEBUG
        if let id = ProcessInfo.processInfo.environment["QOMMONHEALTH_TEST_ARCHIVE"],
           let run = UUID(uuidString: id) {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(run.uuidString, isDirectory: true)
            _store = StateObject(wrappedValue: ArchiveStore(directory: folder))
            return
        }
        #endif
        _store = StateObject(wrappedValue: ArchiveStore())
    }

    var body: some Scene {
        WindowGroup {
            MacArchiveView(store: store, selection: selection, updater: updater)
                .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
                .tint(MacTheme.accent)
                .onAppear {
                    #if DEBUG
                    guard ProcessInfo.processInfo.environment["QOMMONHEALTH_TEST_ARCHIVE"] == nil,
                          NSClassFromString("XCTestCase") == nil else { return }
                    #endif
                    updater.start()
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建档案") { selection.present(.create) }
                    .keyboardShortcut("n")
                    .disabled(store.profile == nil || store.loadError != nil || selection.sheet != nil || selection.editingReport)
            }
            CommandGroup(after: .appInfo) {
                Button("检查更新…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
                Toggle("自动检查更新", isOn: $updater.automaticallyChecksForUpdates)
                Button("更新诊断…") { updater.showDiagnostics() }
                Button("手动下载最新版…") { updater.openDownloadPage() }
                Divider()
                Button("报告模板…") { selection.present(.reportTemplate) }
                    .disabled(selection.sheet != nil || selection.editingReport)
            }
        }
    }
}

enum MacTheme {
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.46, green: 0.83, blue: 0.71, alpha: 1)
        }
        return NSColor(srgbRed: 0.05, green: 0.35, blue: 0.28, alpha: 1)
    })
    static let paper = Color(nsColor: .textBackgroundColor)
    static let muted = Color(nsColor: .controlBackgroundColor)
}

enum MacSheet: Identifiable {
    case profile, create, edit(HealthRecord), reportTemplate
    var id: String {
        switch self {
        case .profile: "profile"
        case .create: "create"
        case .edit(let record): record.id.uuidString
        case .reportTemplate: "template"
        }
    }
}

@MainActor
final class MacSelection: ObservableObject {
    @Published var sheet: MacSheet?
    @Published var department: Department?
    @Published var recordID: UUID?
    @Published var search = ""
    @Published var editingReport = false

    func present(_ sheet: MacSheet) {
        guard self.sheet == nil, !editingReport else { return }
        self.sheet = sheet
    }

    func items(in records: [HealthRecord]) -> [HealthRecord] {
        let keyword = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return records.filter { record in
            guard department == nil || record.department == department else { return false }
            return keyword.isEmpty || record.title.localizedCaseInsensitiveContains(keyword)
                || record.reportHeading?.localizedCaseInsensitiveContains(keyword) == true
                || record.notes.localizedCaseInsensitiveContains(keyword)
                || record.reportOverrides?.values.contains { $0.localizedCaseInsensitiveContains(keyword) } == true
                || record.attachments.contains { item in
                    item.originalName.localizedCaseInsensitiveContains(keyword)
                    || item.reportHeading?.localizedCaseInsensitiveContains(keyword) == true
                    || item.text.localizedCaseInsensitiveContains(keyword)
                    || item.reportOverrides?.values.contains { $0.localizedCaseInsensitiveContains(keyword) } == true
                }
        }
    }

    func selectSaved(_ record: HealthRecord) {
        if department != record.department { department = nil }
        search = ""
        recordID = record.id
    }
}

struct MacArchiveView: View {
    @ObservedObject var store: ArchiveStore
    @ObservedObject var selection: MacSelection
    @ObservedObject var updater: MacUpdater

    var body: some View {
        Group {
            if let issue = store.loadError {
                VStack(spacing: 12) {
                    Label("暂时无法读取档案", systemImage: "folder.badge.questionmark")
                        .font(.title2)
                    Text(issue)
                    Button("重新读取") { store.reload() }
                }
            } else if let profile = store.profile {
                workspace(profile)
            } else {
                MacProfileForm(store: store, profile: nil)
                    .frame(width: 430)
                    .padding(28)
            }
        }
        .frame(minWidth: 960, idealWidth: 1180, maxWidth: .infinity,
               minHeight: 620, idealHeight: 760, maxHeight: .infinity)
        .background(MacTheme.paper)
        .sheet(item: $selection.sheet) { sheet in
            switch sheet {
            case .profile:
                MacProfileForm(store: store, profile: store.profile)
                    .frame(width: 420).padding(28)
            case .create:
                MacRecordEditor(store: store, record: nil, department: selection.department,
                                onSave: selection.selectSaved)
            case .edit(let record):
                MacRecordEditor(store: store, record: record, department: record.department,
                                onSave: selection.selectSaved)
            case .reportTemplate:
                ReportTemplateEditor()
            }
        }
    }

    private func workspace(_ profile: ArchiveProfile) -> some View {
        let visible = selection.items(in: store.records)
        let active = visible.first { $0.id == selection.recordID } ?? visible.first
        return HSplitView {
            sidebar(profile)
                .frame(minWidth: 175, idealWidth: 204, maxWidth: 270)
                .disabled(selection.editingReport)
            records(visible, selected: active?.id)
                .frame(minWidth: 238, idealWidth: 300, maxWidth: 460)
                .disabled(selection.editingReport)
            Group {
                if let active {
                    MacRecordDetail(store: store, record: active, edit: { selection.present(.edit(active)) },
                                    editingChanged: { selection.editingReport = $0 })
                        .id(active.id)
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 42, weight: .light)).foregroundStyle(MacTheme.accent)
                        Text(store.records.isEmpty ? "还没有就诊档案" : "没有符合条件的档案")
                            .font(.title2.weight(.medium))
                        if store.records.isEmpty {
                            Button("新建第一份档案") { selection.present(.create) }
                        } else {
                            Button("查看全部档案") { selection.department = nil; selection.search = "" }
                        }
                    }
                }
            }
            .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
            .background(MacTheme.paper)
        }
    }

    private func sidebar(_ profile: ArchiveProfile) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { selection.present(.profile) } label: {
                HStack(spacing: 9) {
                    Image(systemName: "person.crop.circle").font(.title)
                    Text(profile.name).font(.headline).lineLimit(1)
                    Spacer()
                    Image(systemName: "pencil").foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("编辑档案人信息")
            .padding(.horizontal, 16).padding(.top, 22)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    departmentRow(nil, count: store.records.count)
                    Text("就诊科室").font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary).padding(.leading, 10).padding(.vertical, 8)
                    ForEach(Department.allCases) { item in
                        departmentRow(item, count: store.records.filter { $0.department == item }.count)
                    }
                }
                .padding(.horizontal, 8)
            }
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                Button { selection.present(.reportTemplate) } label: {
                    Label("报告模板", systemImage: "list.number")
                }
                .accessibilityIdentifier("reportTemplate")
                Button { updater.checkForUpdates() } label: {
                    Label("检查更新…", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(!updater.canCheckForUpdates)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18).padding(.bottom, 18)
        }
        .frame(maxHeight: .infinity)
        .background(MacTheme.accent.opacity(0.055))
    }

    private func departmentRow(_ value: Department?, count: Int) -> some View {
        let chosen = selection.department == value
        return Button {
            selection.department = value
            selection.recordID = nil
        } label: {
            HStack {
                Image(systemName: value == nil ? "tray.full" : "folder").frame(width: 16)
                Text(value?.title ?? "全部档案").lineLimit(1)
                Spacer()
                if count > 0 { Text(String(count)).monospacedDigit().foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 10).frame(height: 33)
            .background(MacTheme.accent.opacity(chosen ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(chosen ? MacTheme.accent : Color.primary)
        .accessibilityIdentifier("department-" + (value?.rawValue ?? "all"))
    }

    private func records(_ records: [HealthRecord], selected: UUID?) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("最近档案").font(.title2.weight(.semibold))
                Spacer()
                Button { selection.present(.create) } label: {
                    Label("新建档案", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("newRecord")
            }
            .padding(.horizontal, 16).padding(.top, 20)
            TextField("搜索档案、备注或报告文字", text: $selection.search)
                .textFieldStyle(.roundedBorder)
                .padding(14)
                .accessibilityIdentifier("archiveSearch")
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(records) { record in
                        Button { selection.recordID = record.id } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(record.title).font(.headline).lineLimit(2)
                                HStack {
                                    Text(record.department.title)
                                    Spacer()
                                    Text(record.date, format: .dateTime.year().month().day())
                                }
                                .font(.subheadline).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 15)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(record.title)
                        .background(MacTheme.accent.opacity(selected == record.id ? 0.105 : 0))
                        Divider().padding(.leading, 16)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background(MacTheme.muted)
    }
}

private struct MacProfileForm: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: ArchiveStore
    let profile: ArchiveProfile?
    @State private var name: String
    @State private var birthDate: Date
    @State private var sex: ProfileSex
    @State private var confirmed: Bool
    @State private var error = ""

    init(store: ArchiveStore, profile: ArchiveProfile?) {
        self.store = store
        self.profile = profile
        _name = State(initialValue: profile?.name ?? "")
        _sex = State(initialValue: profile?.sex ?? .unspecified)
        _birthDate = State(initialValue: profile?.birthDate ?? Date())
        _confirmed = State(initialValue: profile != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Label("QommonHealth", systemImage: "cross.case").font(.headline).foregroundStyle(MacTheme.accent)
            Text(profile == nil ? "建立个人档案" : "档案人信息").font(.largeTitle.weight(.bold))
            TextField("姓名", text: $name).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("profileName")
            DatePicker("出生日期", selection: $birthDate, in: ...Date.now, displayedComponents: .date)
                .datePickerStyle(.field)
                .onChange(of: birthDate) { _ in confirmed = true }
            if !confirmed {
                Button("确认出生日期") { confirmed = true }
                    .accessibilityIdentifier("confirmBirthday")
            }
            Picker("性别", selection: $sex) {
                ForEach(ProfileSex.allCases) { value in Text(value.title).tag(value) }
            }
            .pickerStyle(.segmented)
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                if profile == nil {
                    Label("资料保存在这台 Mac 上", systemImage: "lock")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                Spacer()
                Button(profile == nil ? "建立档案" : "保存") {
                    do {
                        try store.saveProfile(ArchiveProfile(name: name, birthDate: birthDate, sex: sex))
                        if profile != nil { dismiss() }
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!confirmed || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("saveProfile")
            }
        }
    }
}
