import AppKit
import Combine
import CryptoKit
import Foundation
import Security

struct ClipPayload: Codable, Equatable {
    var representations: [String: Data]

    var preview: String {
        for type in ["public.utf8-plain-text", "NSStringPboardType"] {
            if let data = representations[type], let text = String(data: data, encoding: .utf8) {
                return text
            }
        }
        if representations["public.rtf"] != nil { return "Rich text clip" }
        if representations["public.html"] != nil { return "Formatted text clip" }
        return "Clipboard clip"
    }
}

struct StoredClip: Identifiable {
    let id: UUID
    let createdAt: Date
    let payload: ClipPayload
}

private struct EncryptedClip: Codable {
    let id: UUID
    let createdAt: Date
    let sealedPayload: Data
}

@MainActor
final class ClipStore: ObservableObject {
    static let maximumClipCount = 30
    private static let captureTypes = [
        "public.utf8-plain-text",
        "NSStringPboardType",
        "public.rtf",
        "com.apple.flat-rtfd",
        "public.html"
    ]

    @Published private(set) var clips: [StoredClip] = []
    private var records: [EncryptedClip] = []
    private let encryptionKey: SymmetricKey
    private let fileURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init() throws {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("LocalClipboardManager", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        fileURL = support.appendingPathComponent("clips.json")
        encoder.outputFormatting = [.sortedKeys]
        encryptionKey = try KeychainKey.loadOrCreate()
        try load()
    }

    func captureCurrentClipboard() {
        let board = NSPasteboard.general
        var representations: [String: Data] = [:]
        for type in Self.captureTypes {
            let pasteboardType = NSPasteboard.PasteboardType(type)
            if let data = board.data(forType: pasteboardType) {
                representations[type] = data
            }
        }
        if representations["public.utf8-plain-text"] == nil,
           let text = board.string(forType: .string) {
            representations["public.utf8-plain-text"] = Data(text.utf8)
        }
        guard !representations.isEmpty else { return }
        insert(ClipPayload(representations: representations))
    }

    func copyToClipboard(_ clip: StoredClip) {
        let item = NSPasteboardItem()
        for (type, data) in clip.payload.representations {
            item.setData(data, forType: NSPasteboard.PasteboardType(type))
        }
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects([item])
    }

    func clearHistory() {
        records.removeAll()
        clips.removeAll()
        do {
            try persist()
        } catch {
            NSLog("Could not clear clipboard history: %@", error.localizedDescription)
        }
    }

    private func insert(_ payload: ClipPayload) {
        if let duplicateIndex = clips.firstIndex(where: { $0.payload == payload }) {
            let previous = records[duplicateIndex]
            let refreshed = EncryptedClip(
                id: previous.id,
                createdAt: Date(),
                sealedPayload: previous.sealedPayload
            )
            records.remove(at: duplicateIndex)
            records.insert(refreshed, at: 0)
            do {
                try persist()
                try refreshPublishedClips()
            } catch {
                NSLog("Could not update clipboard history order: %@", error.localizedDescription)
            }
            return
        }

        do {
            let plaintext = try encoder.encode(payload)
            let sealed = try AES.GCM.seal(plaintext, using: encryptionKey)
            guard let combined = sealed.combined else { return }
            let record = EncryptedClip(id: UUID(), createdAt: Date(), sealedPayload: combined)
            records.insert(record, at: 0)
            if records.count > Self.maximumClipCount {
                records = Array(records.prefix(Self.maximumClipCount))
            }
            try persist()
            try refreshPublishedClips()
        } catch {
            NSLog("Could not save clipboard item: %@", error.localizedDescription)
        }
    }

    private func load() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        records = try decoder.decode([EncryptedClip].self, from: Data(contentsOf: fileURL))
        try refreshPublishedClips()
    }

    private func refreshPublishedClips() throws {
        clips = try records.map { record in
            let box = try AES.GCM.SealedBox(combined: record.sealedPayload)
            let cleartext = try AES.GCM.open(box, using: encryptionKey)
            return StoredClip(
                id: record.id,
                createdAt: record.createdAt,
                payload: try decoder.decode(ClipPayload.self, from: cleartext)
            )
        }
    }

    private func persist() throws {
        let data = try encoder.encode(records)
        try data.write(to: fileURL, options: .atomic)
    }
}

private enum KeychainKey {
    private static let service = "com.localclipboardmanager.encryption"
    private static let account = "clip-history-key"

    static func loadOrCreate() throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return SymmetricKey(data: data)
        }
        guard status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }

        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        return key
    }
}

private struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        "Keychain could not provide the clipboard encryption key (OSStatus \\(status))."
    }
}
