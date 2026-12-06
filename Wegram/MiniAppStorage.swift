import Foundation
import Security
import SwiftUI

struct MiniAppStorageSnapshot: Identifiable, Equatable {
    let id: String
    let modifiedAt: Date
    let count: Int
}

struct MiniAppStorageRestorePrompt {
    let botName: String
    let accountName: String
    let snapshots: [MiniAppStorageSnapshot]
}

typealias MiniAppStorageConfirmation = (MiniAppStorageRestorePrompt, @escaping (String?) -> Void) -> Void
typealias MiniAppStorageHandler = (String, [String: Any], @escaping MiniAppWriteAccessReply, @escaping MiniAppStorageConfirmation) -> Void

/// Cancellation is checked on the storage queue immediately before a mutation.
/// A write already committed cannot be undone by closing the page.
final class MiniAppStorageOperation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}

/// All file/Keychain read-modify-write operations share one queue. Keys are dictionary
/// data, never paths; the namespace comes from the native account, not the webpage.
final class MiniAppStorage {
    static let shared = MiniAppStorage()
    static let maxBytes = 5 * 1024 * 1024
    private let queue = DispatchQueue(label: "Wegram.MiniAppStorage", qos: .userInitiated)
    private let defaults = UserDefaults.standard
    private let servicePrefix = (Bundle.main.bundleIdentifier ?? "Wegram") + ".mini-app-secure.v1"

    enum Command {
        case save(key: String, value: String?)
        case get(key: String)
        case clear
        case candidates(key: String)
        case restore(key: String, snapshot: MiniAppStorageSnapshot)
    }

    enum Output {
        case saved, cleared
        case value(String?, canRestore: Bool)
        case candidates([MiniAppStorageSnapshot])
        case restored(String, retainedOriginal: Bool)
    }

    enum Failure: String, Error {
        case unknown = "UNKNOWN_ERROR"
        case quota = "QUOTA_EXCEEDED"
        case restoreUnavailable = "RESTORE_UNAVAILABLE"
        case storageNotEmpty = "STORAGE_NOT_EMPTY"
        case cancelled = "RESTORE_CANCELLED"
    }

    private struct SecureValues: Codable {
        var version = 1
        var modifiedAt = Date()
        var values: [String: String] = [:]
    }

    private struct Scope {
        let accountID: Int64
        let botID: Int64
        let session: String
    }

    private init() {}

    func execute(accountID: Int64, botID: Int64, secure: Bool, command: Command,
                 operation: MiniAppStorageOperation, completion: @escaping (Result<Output, Failure>) -> Void) {
        queue.async {
            let result: Result<Output, Failure>
            do {
                guard !operation.isCancelled else { throw Failure.cancelled }
                guard accountID > 0, botID > 0 else { throw Failure.unknown }
                let scope = Scope(accountID: accountID, botID: botID, session: self.sessionID(accountID))
                if secure { result = .success(try self.secure(command, scope: scope, operation: operation)) }
                else { result = .success(try self.device(command, scope: scope, operation: operation)) }
            } catch let error as Failure { result = .failure(error) }
            catch { result = .failure(.unknown) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Reuse the same native login namespace for biometric credentials; never accept one from JS.
    func resolveSession(accountID: Int64, operation: MiniAppStorageOperation, completion: @escaping (String?) -> Void) {
        queue.async {
            guard !operation.isCancelled, accountID > 0 else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let session = self.sessionID(accountID)
            DispatchQueue.main.async { completion(operation.isCancelled ? nil : session) }
        }
    }

    /// Normal shutdown keeps the namespace. A real logout retires it, leaving secure
    /// values restorable only after a new native confirmation on a subsequent login.
    func logOut(accountID: Int64) {
        guard accountID > 0 else { return }
        queue.async {
            self.defaults.removeObject(forKey: self.sessionKey(accountID))
            // Retiring the namespace makes any leftover files inaccessible to future
            // API calls even if physical cleanup fails (for example, device locked).
            if let root = try? self.root() {
                try? FileManager.default.removeItem(at: root.appendingPathComponent("\(accountID)", isDirectory: true))
            }
        }
    }

    private func sessionKey(_ accountID: Int64) -> String { "mini-app-storage-session-v1:\(accountID)" }

    private func sessionID(_ accountID: Int64) -> String {
        if let saved = defaults.string(forKey: sessionKey(accountID)), let id = UUID(uuidString: saved) {
            return id.uuidString
        }
        let id = UUID().uuidString
        // Only a random namespace marker is stored in preferences, never secure data.
        defaults.set(id, forKey: sessionKey(accountID))
        return id
    }

    private func root() throws -> URL {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw Failure.unknown
        }
        return support.appendingPathComponent("Wegram/MiniAppDeviceStorage", isDirectory: true)
    }

    private func byteCount(_ values: [String: String]) -> Int {
        values.reduce(0) { $0 + $1.key.utf8.count + $1.value.utf8.count }
    }

    private func device(_ command: Command, scope: Scope, operation: MiniAppStorageOperation) throws -> Output {
        let root = try root()
        let directory = root.appendingPathComponent("\(scope.accountID)/\(scope.session)", isDirectory: true)
        let file = directory.appendingPathComponent("\(scope.botID).json")
        if case .clear = command {
            guard !operation.isCancelled else { throw Failure.cancelled }
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return .cleared
        }
        var values: [String: String] = [:]
        if FileManager.default.fileExists(atPath: file.path) {
            // JSON escaping can expand a valid 5 MiB dictionary by up to six times.
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= Self.maxBytes * 6 + 1024 else { throw Failure.unknown }
            values = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
            guard byteCount(values) <= Self.maxBytes else { throw Failure.unknown }
        }
        switch command {
        case .get(let key): return .value(values[key], canRestore: false)
        case .save(let key, let value):
            values[key] = value
            guard byteCount(values) <= Self.maxBytes else { throw Failure.quota }
            let data = try JSONEncoder().encode(values)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.complete])
            var excludedRoot = root
            var resources = URLResourceValues()
            resources.isExcludedFromBackup = true
            try excludedRoot.setResourceValues(resources)
            guard !operation.isCancelled else { throw Failure.cancelled }
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            return .saved
        default: throw Failure.unknown
        }
    }

    private func service(_ scope: Scope) -> String { "\(servicePrefix).\(scope.accountID).\(scope.botID)" }

    private func query(_ scope: Scope, session: String? = nil) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service(scope),
         kSecAttrAccount as String: session ?? scope.session,
         kSecAttrSynchronizable as String: false]
    }

    private func decode(_ data: Data) throws -> SecureValues {
        guard data.count <= Self.maxBytes * 6 + 1024 else { throw Failure.unknown }
        let record = try JSONDecoder().decode(SecureValues.self, from: data)
        guard record.version == 1, record.values.count <= 10, byteCount(record.values) <= Self.maxBytes else { throw Failure.unknown }
        return record
    }

    private func read(_ scope: Scope, session: String? = nil) throws -> SecureValues? {
        var query = query(scope, session: session)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure.unknown }
        return try decode(data)
    }

    private func delete(_ scope: Scope, session: String? = nil) throws {
        let status = SecItemDelete(query(scope, session: session) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.unknown }
    }

    private func save(_ values: SecureValues, scope: Scope, operation: MiniAppStorageOperation) throws {
        guard values.values.count <= 10, byteCount(values.values) <= Self.maxBytes else { throw Failure.quota }
        guard !operation.isCancelled else { throw Failure.cancelled }
        if values.values.isEmpty { try delete(scope); return }
        let data = try JSONEncoder().encode(values)
        let attributes: [String: Any] = [kSecValueData as String: data,
                                       kSecAttrAccessible as String: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly]
        let query = query(scope)
        guard !operation.isCancelled else { throw Failure.cancelled }
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item.merge(attributes) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure.unknown }
    }

    private func candidates(_ scope: Scope, key: String) throws -> [MiniAppStorageSnapshot] {
        var query = query(scope)
        query.removeValue(forKey: kSecAttrAccount as String)
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let rows = result as? [[String: Any]] else { throw Failure.unknown }
        var snapshots: [MiniAppStorageSnapshot] = []
        for row in rows {
            guard let session = row[kSecAttrAccount as String] as? String, UUID(uuidString: session) != nil,
                  session != scope.session, let data = row[kSecValueData as String] as? Data else { continue }
            let stored = try decode(data)
            if stored.values[key] != nil {
                snapshots.append(MiniAppStorageSnapshot(id: session, modifiedAt: stored.modifiedAt, count: stored.values.count))
            }
        }
        return snapshots.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private func secure(_ command: Command, scope: Scope, operation: MiniAppStorageOperation) throws -> Output {
        switch command {
        case .clear:
            guard !operation.isCancelled else { throw Failure.cancelled }
            try delete(scope)
            return .cleared
        case .get(let key):
            if let value = try read(scope)?.values[key] { return .value(value, canRestore: false) }
            return .value(nil, canRestore: !(try candidates(scope, key: key)).isEmpty)
        case .save(let key, let value):
            var stored = try read(scope) ?? SecureValues()
            stored.values[key] = value
            stored.modifiedAt = Date()
            try save(stored, scope: scope, operation: operation)
            return .saved
        case .candidates(let key):
            guard (try read(scope))?.values.isEmpty ?? true else { throw Failure.storageNotEmpty }
            let available = try candidates(scope, key: key)
            guard !available.isEmpty else { throw Failure.restoreUnavailable }
            return .candidates(available)
        case .restore(let key, let snapshot):
            guard snapshot.id != scope.session, UUID(uuidString: snapshot.id) != nil else { throw Failure.restoreUnavailable }
            guard (try read(scope))?.values.isEmpty ?? true else { throw Failure.storageNotEmpty }
            guard let source = try read(scope, session: snapshot.id), source.modifiedAt == snapshot.modifiedAt,
                  source.values.count == snapshot.count, let value = source.values[key] else { throw Failure.restoreUnavailable }
            // One Keychain item contains the whole dictionary: restoration never
            // exposes a partially copied set of keys if the process is interrupted.
            var restored = source
            restored.modifiedAt = Date()
            try save(restored, scope: scope, operation: operation)
            var retained = false
            do { try delete(scope, session: snapshot.id) } catch { retained = true }
            return .restored(value, retainedOriginal: retained)
        }
    }
}

/// Restore is deliberately native and explicit. No secrets or webpage-provided
/// key labels are displayed; selecting a prior session does not authorize it yet.
struct MiniAppStorageRestoreDialog: View {
    let prompt: MiniAppStorageRestorePrompt
    let onAnswer: (String?) -> Void
    @State private var selection: String?
    @AccessibilityFocusState private var titleFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(0.55).ignoresSafeArea().accessibilityHidden(true)
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("恢复小程序安全数据？").font(.headline)
                                .accessibilityAddTraits(.isHeader).accessibilityFocused($titleFocused)
                            Text("允许「\(prompt.botName)」恢复当前 Telegram 账号（\(prompt.accountName)）之前保存在这台设备上的安全数据。所选记录的全部项目都会恢复，并可由此小程序读取；不是只恢复它刚请求的一项。")
                                .font(.body).foregroundStyle(WeUIStyle.secondaryText)
                            ForEach(prompt.snapshots) { snapshot in
                                Button { selection = snapshot.id } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(snapshot.modifiedAt, format: .dateTime.year().month().day().hour().minute())
                                            Text("\(snapshot.count) 项安全数据").font(.caption).foregroundStyle(WeUIStyle.secondaryText)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: selection == snapshot.id ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selection == snapshot.id ? WeUIStyle.brand : WeUIStyle.tertiaryText)
                                            .accessibilityHidden(true)
                                    }
                                    .padding(.vertical, 12).contentShape(Rectangle())
                                }
                                .accessibilityAddTraits(selection == snapshot.id ? .isSelected : [])
                                WeChatSeparator()
                            }
                            Text("仅恢复同一 Telegram 账号与同一机器人的记录。未设置设备锁屏密码、钥匙串不可用或旧记录已被系统删除时，不能恢复。")
                                .font(.footnote).foregroundStyle(WeUIStyle.tertiaryText)
                        }.padding(24)
                    }.scrollBounceBehavior(.basedOnSize)
                    WeChatSeparator()
                    if dynamicTypeSize.isAccessibilitySize {
                        cancelButton
                        WeChatSeparator()
                        restoreButton
                    } else {
                        HStack(spacing: 0) {
                            cancelButton
                            Rectangle().fill(WeUIStyle.separator).frame(width: 0.5)
                            restoreButton
                        }.fixedSize(horizontal: false, vertical: true)
                    }
                }
                .foregroundStyle(WeUIStyle.primaryText)
                .frame(maxWidth: 380, maxHeight: geometry.size.height * 0.85)
                .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(.horizontal, 16)
                .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { onAnswer(nil) }
            }
        }
        .buttonStyle(WeUICellButtonStyle())
        .onAppear { titleFocused = true }
    }

    private var cancelButton: some View {
        Button { onAnswer(nil) } label: {
            Text("不恢复").frame(maxWidth: .infinity, minHeight: 64).foregroundStyle(WeUIStyle.secondaryText)
        }
    }

    private var restoreButton: some View {
        Button { onAnswer(selection) } label: {
            Text("允许恢复").frame(maxWidth: .infinity, minHeight: 64)
                .foregroundStyle(selection == nil ? WeUIStyle.tertiaryText : WeUIStyle.link)
        }.disabled(selection == nil)
    }
}
