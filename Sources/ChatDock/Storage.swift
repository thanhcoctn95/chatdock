import Foundation

/// Disk use of each account's WebKit data store, split into cache (safe to clear any time) and
/// data (cookies, local storage, IndexedDB… clearing it signs the account out).
struct StorageUsage: Equatable {
    var data: Int64 = 0
    var cache: Int64 = 0
    var total: Int64 { data + cache }
}

enum StorageMeter {
    /// WebKit keeps every identified data store under this folder, one sub-folder per UUID.
    static var storesFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/WebKit", isDirectory: true)
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "vn.chatdock.ChatDock", isDirectory: true)
            .appendingPathComponent("WebsiteDataStore", isDirectory: true)
    }

    /// Sub-folders WebKit clears for `WKWebsiteDataTypeDiskCache`.
    static let cacheFolders: Set<String> = ["NetworkCache", "MediaCache"]

    static func folder(for id: UUID, in root: URL = storesFolder) -> URL {
        root.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
    }

    static func measure(_ ids: [UUID], in root: URL = storesFolder) async -> [UUID: StorageUsage] {
        await Task.detached(priority: .utility) {
            var result: [UUID: StorageUsage] = [:]
            for id in ids { result[id] = usage(of: folder(for: id, in: root)) }
            return result
        }.value
    }

    static func usage(of folder: URL) -> StorageUsage {
        var usage = StorageUsage()
        let manager = FileManager.default
        guard let children = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            return usage
        }
        for child in children {
            let size = allocatedSize(of: child)
            if cacheFolders.contains(child.lastPathComponent) { usage.cache += size } else { usage.data += size }
        }
        return usage
    }

    static func allocatedSize(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        let values = try? url.resourceValues(forKeys: keys)
        if values?.isRegularFile == true {
            return Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else {
            return 0
        }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
