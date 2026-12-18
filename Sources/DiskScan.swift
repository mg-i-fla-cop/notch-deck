import Foundation

/// One row of the disk report: a file or folder in the home, one or two levels down.
struct DiskEntry: Identifiable, Equatable {
    let url: URL
    let size: Int64
    /// False when macOS did not let the app read the folder.
    let readable: Bool
    /// Shown for context but never selectable.
    let protected: Bool
    var id: String { url.path }
}

/// Measures the home two levels deep. Foundation only, so build.sh can test it on its own.
enum DiskScan {
    /// Second-level paths that hold app data, synced cloud files or mail: deleting them breaks things.
    private static let keep: Set<String> = [
        "Library/Application Support", "Library/Containers", "Library/Group Containers",
        "Library/Mobile Documents", "Library/CloudStorage", "Library/Mail", "Library/Messages",
        "Library/Keychains", "Library/Preferences", "Library/Accounts", "Library/Safari",
        "Music/Music", "Pictures/Photos Library.photoslibrary",
    ]
    /// Reading these asks for access to other apps' data on every folder: measured as not accessible.
    private static let skip: Set<String> = ["Library/Containers", "Library/Group Containers"]

    static func relative(_ url: URL, home: URL) -> String {
        let base = home.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path == base ? "" : String(path.dropFirst(base.count + 1))
    }

    static func isProtected(_ url: URL, home: URL) -> Bool {
        let rel = relative(url, home: home)
        if rel.isEmpty || keep.contains(rel) { return true }
        if ["photoslibrary", "musiclibrary", "photolibrary"].contains(url.pathExtension) { return true }
        // Top-level folders (Documents, Desktop, Library…) stay; their contents can go.
        return !rel.contains("/") && isDirectory(url)
    }

    static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])).map { $0.isDirectory == true && $0.isSymbolicLink != true } ?? false
    }

    /// Allocated bytes of a file or folder, nil when it cannot be read.
    static func size(of url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        if values.isSymbolicLink == true || values.isDirectory != true { return Int64(values.totalFileAllocatedSize ?? 0) }
        guard (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil,
              let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [],
                                                         errorHandler: { _, _ in true }) else { return nil }
        var total: Int64 = 0
        for case let item as URL in walker {
            total += Int64((try? item.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// The heaviest `limit` entries across both levels, then the ones that could not be read.
    static func scan(home: URL, limit: Int = 15) -> [DiskEntry] {
        let fm = FileManager.default
        var all: [DiskEntry] = []
        func entry(_ url: URL, _ size: Int64?) -> DiskEntry {
            DiskEntry(url: url, size: size ?? 0, readable: size != nil, protected: isProtected(url, home: home))
        }
        for top in (try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)) ?? [] where top.lastPathComponent != ".Trash" {
            guard isDirectory(top) else { all.append(entry(top, size(of: top))); continue }
            guard let children = try? fm.contentsOfDirectory(at: top, includingPropertiesForKeys: nil) else {
                all.append(entry(top, nil)); continue
            }
            var total: Int64 = 0
            for child in children {
                let measured = skip.contains(relative(child, home: home)) ? nil : size(of: child)
                total += measured ?? 0
                all.append(entry(child, measured))
            }
            all.append(entry(top, total))
        }
        let heaviest = all.filter(\.readable).sorted { $0.size > $1.size }.prefix(limit)
        // macOS hides dozens of tiny system folders in ~/Library: list only the ones a person would look for.
        let unreadable = all.filter { !$0.readable && ($0.protected || !relative($0.url, home: home).contains("/")) }.sorted { $0.id < $1.id }
        return Array(heaviest) + unreadable
    }
}
