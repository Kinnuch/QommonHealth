import SwiftUI

struct ProfileView: View {
    let profile: ArchiveProfile?
    @ObservedObject var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var nameFocused: Bool
    @State private var name: String
    @State private var birthday: Date?
    @State private var sex: ProfileSex
    @State private var showsBirthday = false
    @State private var errorMessage: String?

    init(profile: ArchiveProfile?, store: ArchiveStore) {
        self.store = store
        self.profile = profile
        _name = State(initialValue: profile?.name ?? "")
        _birthday = State(initialValue: profile?.birthDate)
        _sex = State(initialValue: profile?.sex ?? .unspecified)
    }

    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && birthday != nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    ArchiveWordmark()
                    Spacer()
                    if profile != nil {
                        Button("取消") { dismiss() }
                            .frame(minHeight: 44)
                    }
                }
                .padding(.top, 16)
                if profile == nil {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("建立个人档案")
                                .font(.largeTitle.weight(.bold))
                            Text("把就诊记录和检查报告收在一起。")
                                .font(.subheadline)
                                .foregroundStyle(ArchiveTheme.secondaryInk)
                        }
                        Spacer(minLength: 0)
                        if !typeSize.isAccessibilitySize {
                            ReportDrawing().frame(width: 94, height: 98)
                        }
                    }
                    .padding(.vertical, 32)
                } else {
                    Text("档案人信息")
                        .font(.largeTitle.weight(.bold))
                        .padding(.vertical, 32)
                }
                fieldTitle("姓名")
                TextField("输入档案人的姓名", text: $name)
                    .focused($nameFocused)
                    .textContentType(.name)
                    .submitLabel(.done)
                    .onSubmit { nameFocused = false }
                    .frame(minHeight: 50)
                    .accessibilityLabel("姓名")
                rule
                fieldTitle("出生日期")
                Button {
                    nameFocused = false
                    showsBirthday = true
                } label: {
                    HStack {
                        if let birthday {
                            Text(birthday, format: .dateTime.year().month().day())
                        } else {
                            Text("选择出生日期").foregroundStyle(ArchiveTheme.secondaryInk)
                        }
                        Spacer()
                        Image(systemName: "calendar")
                    }.frame(minHeight: 50).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profileBirthday")
                rule
                fieldTitle("性别")
                Picker("性别", selection: $sex) {
                    ForEach(ProfileSex.allCases, id: \.self) { value in
                        Text(value.title).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.vertical, 12)
            }
            .padding(.horizontal, 24)
        }
        #if !targetEnvironment(macCatalyst)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 12) {
                if profile == nil {
                    Label("资料保存在本机", systemImage: "lock")
                        .font(.footnote)
                        .foregroundStyle(ArchiveTheme.secondaryInk)
                }
                Button {
                    save()
                } label: {
                    HStack {
                        Text(profile == nil ? "建立档案" : "保存修改")
                        if profile == nil { Image(systemName: "arrow.right") }
                    }
                }
                .buttonStyle(ArchiveActionStyle())
                .disabled(!isValid)
                .opacity(isValid ? 1 : 0.46)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .background(ArchiveTheme.paper)
        }
        .background(ArchiveTheme.paper)
        .foregroundStyle(ArchiveTheme.ink)
        .sheet(isPresented: $showsBirthday) {
            BirthdayPicker(initial: birthday) { birthday = $0 }
                #if !targetEnvironment(macCatalyst)
                .presentationDetents([.height(350), .large])
                .presentationDragIndicator(.visible)
                #endif
        }
        .alert("无法保存档案人信息", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private var rule: some View { Rectangle().fill(ArchiveTheme.rule).frame(height: 1) }

    private func fieldTitle(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ArchiveTheme.secondaryInk)
            .padding(.top, 22)
    }

    private func save() {
        guard let birthday, isValid else { return }
        do {
            try store.saveProfile(ArchiveProfile(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                 birthDate: birthday, sex: sex))
            if profile != nil { dismiss() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct BirthdayPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Date
    let onSelect: (Date) -> Void

    init(initial: Date?, onSelect: @escaping (Date) -> Void) {
        _selection = State(initialValue: initial ?? Calendar.current.date(from: DateComponents(year: 1990, month: 1, day: 1)) ?? Date())
        self.onSelect = onSelect
    }

    var body: some View {
        ArchiveNavigation {
            DatePicker("出生日期", selection: $selection, in: ...Date.now, displayedComponents: .date)
                #if targetEnvironment(macCatalyst)
                .datePickerStyle(.automatic)
                #else
                .datePickerStyle(.wheel)
                #endif
                .labelsHidden()
                .navigationTitle("出生日期")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("确定") { onSelect(selection); dismiss() }
                    }
                }
        }
    }
}
