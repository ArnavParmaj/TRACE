import Foundation

/// Where a watch entry waits until it is saved. WatchConnectivity hands an entry over once; if the
/// phone then failed to save it, it would be lost. So the raw entry goes to a file first and the
/// file goes only after a successful save (WATCH-DESIGN §1). `acked` is what the watch reads back.
enum WatchInbox {
    private static let ackKey = "watchAckedIDs"
    private static let rejectKey = "watchRejectedIDs"
    /// Tests point these at a scratch folder and suite; the app uses the defaults.
    nonisolated(unsafe) static var directory = URL.applicationSupportDirectory.appending(path: "WatchInbox", directoryHint: .isDirectory)
    nonisolated(unsafe) static var defaults = UserDefaults.standard

    private static var dir: URL {
        let d = directory
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// False when it could not be written: the entry is then lost, so the caller must not pretend otherwise.
    @discardableResult
    static func store(_ info: [String: Any], id: UUID) -> Bool {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0) else { return false }
        // Until first unlock, so an entry that arrives with the phone locked in a pocket is kept.
        return (try? data.write(to: dir.appending(path: "\(id).plist"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
    }

    static func pending() -> [(file: URL, info: [String: Any])] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "plist" }.compactMap { f -> (file: URL, info: [String: Any])? in
            guard let d = try? Data(contentsOf: f),
                  let info = (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any] else {
                try? FileManager.default.removeItem(at: f)   // unreadable: nothing to retry
                return nil
            }
            return (f, info)
        }
        // Oldest first by when the rider acted, so two edits to one expense apply in the order they were made.
        .sorted { a, b in
            let x = a.info["at"] as? TimeInterval ?? 0, y = b.info["at"] as? TimeInterval ?? 0
            return x != y ? x < y : a.file.lastPathComponent < b.file.lastPathComponent
        }
    }

    static func remove(_ file: URL) { try? FileManager.default.removeItem(at: file) }

    /// The last 200 saved ids, oldest first. Also the de-dupe key for a redelivery.
    static var acked: [UUID] {
        (defaults.stringArray(forKey: ackKey) ?? []).compactMap(UUID.init)
    }

    /// Entries the phone refused. Kept so the next snapshot can tell the watch.
    static var rejected: [UUID] {
        (defaults.stringArray(forKey: rejectKey) ?? []).compactMap(UUID.init)
    }

    static func reject(_ id: UUID) {
        var ids = defaults.stringArray(forKey: rejectKey) ?? []
        ids.append(id.uuidString)
        defaults.set(Array(ids.suffix(50)), forKey: rejectKey)
    }

    static func ack(_ id: UUID) {
        var ids = defaults.stringArray(forKey: ackKey) ?? []
        ids.append(id.uuidString)
        defaults.set(Array(ids.suffix(200)), forKey: ackKey)
    }

    /// Saves every waiting entry with `apply`. An entry whose save throws stays on disk for the next
    /// call; one already acked is dropped (a redelivery); one that cannot be read is dropped.
    /// Returns how many were newly saved.
    @discardableResult
    static func process(_ apply: (WatchMessage) throws -> Void) -> Int {
        var saved = 0
        for (file, info) in pending() {
            guard let msg = WatchMessage(userInfo: info) else { remove(file); continue }
            if !acked.contains(msg.id) {
                do { try apply(msg) } catch { continue }
                ack(msg.id)
                saved += 1
            }
            remove(file)
        }
        return saved
    }
}
