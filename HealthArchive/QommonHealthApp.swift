import SwiftUI

@main
struct QommonHealthApp: App {
    @StateObject private var store: ArchiveStore

    init() {
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["QOMMONHEALTH_TEST_ARCHIVE"],
           let testID = UUID(uuidString: value) {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(testID.uuidString, isDirectory: true)
            _store = StateObject(wrappedValue: ArchiveStore(directory: folder))
            return
        }
        #endif
        _store = StateObject(wrappedValue: ArchiveStore())
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let issue = store.loadError {
                    VStack(spacing: 16) {
                        Label("暂时无法读取档案", systemImage: "folder.badge.questionmark")
                            .font(.title2.weight(.semibold))
                        Text(issue).foregroundStyle(.secondary)
                        Button("重新读取") { store.reload() }
                    }
                    .multilineTextAlignment(.center)
                    .padding()
                } else if let profile = store.profile {
                    ArchiveHomeView(profile: profile)
                } else {
                    ProfileView(profile: nil)
                }
            }
            #if targetEnvironment(macCatalyst)
            .frame(maxWidth: store.profile == nil ? 570 : 820)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ArchiveTheme.paper)
            #endif
            .environmentObject(store)
            .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
            .tint(ArchiveTheme.accent)
        }
    }
}
