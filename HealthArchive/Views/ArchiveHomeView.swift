import SwiftUI

private enum HomeSheet: Identifiable {
    case profile, newRecord, reportTemplate, detail(UUID)

    var id: String {
        switch self {
        case .profile: "profile"
        case .newRecord: "new"
        case .reportTemplate: "template"
        case .detail(let id): id.uuidString
        }
    }
}

struct ArchiveHomeView: View {
    let profile: ArchiveProfile
    @ObservedObject var store: ArchiveStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var department: Department?
    @State private var sheet: HomeSheet?

    private var matchingRecords: [HealthRecord] {
        guard let department else { return store.records }
        return store.records.filter { $0.department == department }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    ArchiveWordmark()
                    Spacer()
                    Button { sheet = .reportTemplate } label: {
                        Image(systemName: "list.number").frame(width: 40, height: 44)
                    }
                    .accessibilityLabel("报告模板")
                    Button {
                        sheet = .profile
                    } label: {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 25, weight: .regular))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("编辑档案人信息")
                }
                .padding(.top, 6)
                .padding(.bottom, 20)

                VStack(alignment: .leading, spacing: 12) {
                    Text("健康档案")
                        .font(.largeTitle.weight(.bold))
                    Text("\(profile.name) · 共 \(store.records.count) 份档案")
                        .font(.subheadline)
                        .foregroundStyle(ArchiveTheme.secondaryInk)
                }
                .padding(.trailing, typeSize.isAccessibilitySize ? 0 : 110)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 28)
                .background(alignment: .trailing) {
                    if !typeSize.isAccessibilitySize {
                        ReportDrawing().frame(width: 106, height: 106).padding(.trailing, 8)
                    }
                }
                .background(ArchiveTheme.mint, in: RoundedRectangle(cornerRadius: 16))

                ArchiveAdaptiveRow(spacing: 12) {
                    sectionTitle.frame(maxWidth: .infinity, alignment: .leading)
                    departmentMenu
                }
                .padding(.top, 26)
                Rectangle().fill(ArchiveTheme.rule).frame(height: 1)
                if matchingRecords.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(department == nil ? "还没有就诊档案" : "该科室暂无档案")
                            .font(.headline)
                        if department == nil {
                            Text("从一次就诊开始，添加报告或填写记录。")
                                .font(.subheadline)
                                .foregroundStyle(ArchiveTheme.secondaryInk)
                        } else {
                            Button("查看全部科室") { department = nil }
                                .frame(minHeight: 44)
                        }
                    }
                    .padding(.vertical, 30)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(matchingRecords) { record in
                            Button { sheet = .detail(record.id) } label: {
                                RecordRow(record: record)
                            }
                            .buttonStyle(.plain)
                            Rectangle().fill(ArchiveTheme.rule).frame(height: 0.7)
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
        }
        .background(ArchiveTheme.paper)
        .foregroundStyle(ArchiveTheme.ink)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button { sheet = .newRecord } label: {
                Label("新建档案", systemImage: "plus")
            }
            .buttonStyle(ArchiveActionStyle())
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
            .background(ArchiveTheme.paper)
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .profile:
                ProfileView(profile: profile, store: store)
            case .reportTemplate:
                ReportTemplateEditor()
            case .newRecord:
                ArchiveNavigation { RecordEditorView(store: store) }
            case .detail(let id):
                ArchiveNavigation { RecordDetailView(recordID: id, store: store) }
            }
        }
    }

    private var sectionTitle: some View {
        Text("最近档案")
            .font(.title2.weight(.bold))
            .fixedSize(horizontal: true, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var departmentMenu: some View {
        Menu {
            Picker("按科室筛选", selection: $department) {
                Text("全部科室").tag(Optional<Department>.none)
                ForEach(Department.allCases) { value in
                    Text(value.title).tag(Optional(value))
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease")
                Text(department?.title ?? "全部科室")
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.subheadline.weight(.medium))
            .fixedSize(horizontal: true, vertical: true)
            .frame(minHeight: 44)
        }
        .accessibilityLabel("按科室筛选")
        .accessibilityValue(department?.title ?? "全部科室")
    }
}

private struct RecordRow: View {
    let record: HealthRecord

    var body: some View {
        HStack(spacing: 15) {
            VStack(spacing: 2) {
                Text(record.date, format: .dateTime.day(.twoDigits))
                    .font(.system(.title, design: .rounded).weight(.medium))
                Text(record.date, format: .dateTime.year().month(.twoDigits))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(ArchiveTheme.secondaryInk)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                Text(record.title).font(.headline).multilineTextAlignment(.leading)
                ArchiveAdaptiveRow(spacing: 10, verticalSpacing: 4) {
                    departmentLabel
                    attachmentLabel
                }
                .font(.caption)
                .foregroundStyle(ArchiveTheme.secondaryInk)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ArchiveTheme.secondaryInk)
        }
        .padding(.vertical, 17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(record.title)，\(record.department.title)，\(record.date, format: .dateTime.year().month().day())，\(record.attachments.count) 份文档"))
    }

    private var departmentLabel: some View {
        Text(record.department.title)
    }

    @ViewBuilder private var attachmentLabel: some View {
        if !record.attachments.isEmpty {
            Label("\(record.attachments.count) 份文档", systemImage: "paperclip")
        }
    }
}
