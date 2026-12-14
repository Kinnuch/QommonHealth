import Combine
import Foundation

enum ProfileSex: String, CaseIterable, Identifiable, Codable, Sendable {
    case unspecified, female, male, other
    var id: Self { self }

    var title: String {
        switch self {
        case .unspecified: "未填写"
        case .female: "女"
        case .male: "男"
        case .other: "其他"
        }
    }
}

struct ArchiveProfile: Codable, Hashable, Sendable {
    var name: String
    var birthDate: Date
    var sex: ProfileSex
}

enum Department: String, CaseIterable, Identifiable, Codable, Sendable {
    case generalMedicine, cardiology, endocrinology, respiratory, gastroenterology
    case neurology, orthopedics, surgery, breastSurgery, obstetricsGynecology, pediatrics
    case dermatology, ophthalmology, ent, dentistry, urology
    case psychiatry, rehabilitation, physicalExam, other

    var id: Self { self }

    var title: String {
        switch self {
        case .generalMedicine: "全科医学科"
        case .cardiology: "心血管内科"
        case .endocrinology: "内分泌科"
        case .respiratory: "呼吸内科"
        case .gastroenterology: "消化内科"
        case .neurology: "神经内科"
        case .orthopedics: "骨科"
        case .surgery: "普通外科"
        case .breastSurgery: "乳腺科"
        case .obstetricsGynecology: "妇产科"
        case .pediatrics: "儿科"
        case .dermatology: "皮肤科"
        case .ophthalmology: "眼科"
        case .ent: "耳鼻喉科"
        case .dentistry: "口腔科"
        case .urology: "泌尿外科"
        case .psychiatry: "精神科"
        case .rehabilitation: "康复医学科"
        case .physicalExam: "体检科"
        case .other: "其他科室"
        }
    }

    var symbol: String {
        switch self {
        case .generalMedicine: "stethoscope"
        case .cardiology: "heart"
        case .endocrinology, .urology: "drop"
        case .respiratory: "lungs"
        case .gastroenterology, .breastSurgery, .dentistry: "cross.case"
        case .neurology: "brain"
        case .orthopedics, .rehabilitation: "figure.walk"
        case .surgery: "bandage"
        case .obstetricsGynecology: "figure.2.and.child.holdinghands"
        case .pediatrics: "teddybear"
        case .dermatology: "hand.raised"
        case .ophthalmology: "eye"
        case .ent: "ear"
        case .psychiatry: "brain.head.profile"
        case .physicalExam: "list.clipboard"
        case .other: "cross"
        }
    }
}

struct ArchiveAttachment: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var originalName: String
    var storedName: String
    var text: String
    var pageCount = 1
    var reportOverrides: [String: String]? = nil
}

struct HealthRecord: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var date: Date
    var department: Department
    var notes = ""
    var attachments: [ArchiveAttachment] = []
    var reportOverrides: [String: String]? = nil
}

enum ArchivePaths {
    static func archiveDirectory(in directory: URL? = nil) throws -> URL {
        if let directory { return try makeDirectory(directory) }
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        return try makeDirectory(support.appendingPathComponent("QommonHealth", isDirectory: true))
    }

    static func attachmentsDirectory(in directory: URL? = nil) throws -> URL {
        let archive = try archiveDirectory(in: directory)
        return try makeDirectory(archive.appendingPathComponent("Originals", isDirectory: true))
    }

    static func fileURL(for storedName: String, in directory: URL? = nil) throws -> URL {
        guard !storedName.isEmpty, storedName != ".", storedName != "..",
              !storedName.contains("/"), !storedName.contains("\\"),
              storedName.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw ArchiveError.invalidAttachment
        }
        return try attachmentsDirectory(in: directory).appendingPathComponent(storedName, isDirectory: false)
    }

    #if os(macOS) || targetEnvironment(macCatalyst)
    static let directoryAttributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
    static let fileAttributes: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
    static let writeOptions: Data.WritingOptions = [.atomic]
    #else
    static let directoryAttributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete]
    static let fileAttributes = directoryAttributes
    static let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtection]
    #endif

    private static func makeDirectory(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true,
            attributes: directoryAttributes
        )
        return url
    }
}

enum ArchiveError: LocalizedError {
    case missingName, missingTitle, invalidBirthday, missingProfile
    case invalidAttachment, unsupportedFormat, unreadableArchive, changedReport

    var errorDescription: String? {
        switch self {
        case .changedReport: "档案或报告已发生变化，请重新打开后编辑。"
        case .missingName: "请输入档案人的姓名。"
        case .missingTitle: "请输入档案名称。"
        case .invalidBirthday: "出生日期应为今天或更早。"
        case .missingProfile: "请先填写档案人信息。"
        case .invalidAttachment: "附件位置无效，请重新导入。"
        case .unsupportedFormat: "本机档案由更新版本的应用创建，请更新应用后重试。"
        case .unreadableArchive: "暂时无法读取本机档案，请检查文件是否完整，或稍后重新读取。"
        }
    }
}

private struct ArchiveSnapshot: Codable {
    var version = 1
    var profile: ArchiveProfile?
    var records: [HealthRecord] = []

    // SwiftUI uses these identifiers to resolve a row and its editable attachments.
    func validate() throws {
        guard version == 1 else { throw ArchiveError.unsupportedFormat }
        guard records.isEmpty || profile != nil,
              Set(records.map(\.id)).count == records.count else { throw ArchiveError.unreadableArchive }
        for record in records where Set(record.attachments.map(\.id)).count != record.attachments.count {
            throw ArchiveError.invalidAttachment
        }
    }
}

@MainActor
final class ArchiveStore: ObservableObject {
    @Published private(set) var profile: ArchiveProfile?
    @Published private(set) var records: [HealthRecord] = []
    @Published private(set) var loadError: String?

    let directory: URL?

    init(directory: URL? = nil) {
        self.directory = directory
        reload()
    }

    func reload() {
        do {
            let url = try snapshotURL()
            let snapshot: ArchiveSnapshot
            do {
                let data = try Data(contentsOf: url)
                snapshot = try JSONDecoder().decode(ArchiveSnapshot.self, from: data)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                snapshot = ArchiveSnapshot()
            }
            try snapshot.validate()
            profile = snapshot.profile
            records = Self.ordered(snapshot.records)
            loadError = nil
        } catch {
            loadError = (error as? ArchiveError)?.localizedDescription ?? ArchiveError.unreadableArchive.localizedDescription
        }
    }

    func saveProfile(_ value: ArchiveProfile) throws {
        var value = value
        value.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.name.isEmpty else { throw ArchiveError.missingName }
        guard Calendar.current.startOfDay(for: value.birthDate) <= Date() else {
            throw ArchiveError.invalidBirthday
        }
        try commit(ArchiveSnapshot(profile: value, records: records))
    }

    func saveRecord(_ value: HealthRecord) throws {
        guard profile != nil else { throw ArchiveError.missingProfile }
        var value = value
        value.title = value.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.title.isEmpty else { throw ArchiveError.missingTitle }
        let old = records.first { $0.id == value.id }
        var updated = records.filter { $0.id != value.id }
        updated.insert(value, at: 0)
        try commit(ArchiveSnapshot(profile: profile, records: Self.ordered(updated)))
        removeUnusedOriginals(from: old?.attachments ?? [])
    }

    /// Validate the entire comparison before committing a single archive snapshot.
    func saveReportEdits(_ edited: [HealthRecord]) throws {
        guard !edited.isEmpty else { return }
        guard profile != nil else { throw ArchiveError.missingProfile }
        var pending: [UUID: HealthRecord] = [:]
        for edit in edited {
            guard pending.updateValue(edit, forKey: edit.id) == nil else { throw ArchiveError.changedReport }
        }
        var updated = records
        for index in updated.indices {
            guard let edit = pending.removeValue(forKey: updated[index].id) else { continue }
            var reports: [UUID: ArchiveAttachment] = [:]
            for document in edit.attachments {
                guard reports.updateValue(document, forKey: document.id) == nil else {
                    throw ArchiveError.changedReport
                }
            }
            updated[index].reportOverrides = edit.reportOverrides
            for row in updated[index].attachments.indices {
                let id = updated[index].attachments[row].id
                guard let change = reports.removeValue(forKey: id) else { throw ArchiveError.changedReport }
                updated[index].attachments[row].reportOverrides = change.reportOverrides
            }
            guard reports.isEmpty else { throw ArchiveError.changedReport }
        }
        guard pending.isEmpty else { throw ArchiveError.changedReport }
        try commit(ArchiveSnapshot(profile: profile, records: updated))
    }

    func deleteRecord(id: UUID) throws {
        guard let old = records.first(where: { $0.id == id }) else { return }
        try commit(ArchiveSnapshot(profile: profile, records: records.filter { $0.id != id }))
        removeUnusedOriginals(from: old.attachments)
    }

    private static func ordered(_ records: [HealthRecord]) -> [HealthRecord] {
        records.sorted { $0.date > $1.date }
    }

    private func snapshotURL() throws -> URL {
        try ArchivePaths.archiveDirectory(in: directory).appendingPathComponent("archive.json")
    }

    private func commit(_ snapshot: ArchiveSnapshot) throws {
        // Keep the existing file intact if a previous load failed.
        guard loadError == nil else { throw ArchiveError.unreadableArchive }
        try snapshot.validate()
        let url = try snapshotURL()
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: url, options: ArchivePaths.writeOptions)
        profile = snapshot.profile
        records = snapshot.records
    }

    private func removeUnusedOriginals(from previous: [ArchiveAttachment]) {
        guard !previous.isEmpty else { return }
        let retained = Set(records.flatMap { $0.attachments.map(\.storedName) })
        for attachment in previous where !retained.contains(attachment.storedName) {
            if let url = try? ArchivePaths.fileURL(for: attachment.storedName, in: directory) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}
