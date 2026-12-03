import Foundation

public struct InboxMessage: Sendable, Equatable {
    public let session: String
    public let text: String
}

public enum InboxOutcome: String, Sendable, Equatable {
    case delivered, queued, notOpen, ended, expired, invalid

    public var delivered: Bool {
        self == .delivered || self == .queued
    }
}

public struct InboxRequest: Sendable, Equatable {
    public let id: String
    public let message: InboxMessage?
    public let isExpired: Bool
    let fields: JSONValue
    let claimed: URL
}

public struct Inbox: Sendable {
    public let folder: URL
    public var maxAge: TimeInterval = 120
    public var keepResults: TimeInterval = 86_400

    public init(folder: URL = Inbox.location) {
        self.folder = folder
    }

    public static var location: URL {
        AccountsFile.location.deletingLastPathComponent().appending(path: "code-inbox")
    }

    var claimedFolder: URL { folder.appending(path: "claimed") }
    var doneFolder: URL { folder.appending(path: "done") }

    public func prepare() {
        for directory in [folder, claimedFolder, doneFolder] {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }

    public func take(now: Date = .now) -> [InboxRequest] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else { return [] }
        prepare()
        var taken: [InboxRequest] = []
        for file in entries.filter({ $0.pathExtension == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let written = (try? file.resourceValues(forKeys: keys).contentModificationDate) ?? now
            let claimed = claimedFolder.appending(path: file.lastPathComponent)
            guard rename(file.path, claimed.path) == 0 else { continue }
            let fields = (try? Data(contentsOf: claimed)).flatMap { try? JSONSerialization.jsonObject(with: $0) }.map(JSONValue.init) ?? .null
            var message: InboxMessage?
            if let session = fields["session"]?.string, let text = fields["text"]?.string,
               !session.isEmpty, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                message = InboxMessage(session: session, text: text)
            }
            taken.append(InboxRequest(
                id: file.deletingPathExtension().lastPathComponent, message: message,
                isExpired: now.timeIntervalSince(written) > maxAge, fields: fields, claimed: claimed
            ))
        }
        return taken
    }

    public func finish(_ request: InboxRequest, _ outcome: InboxOutcome, at date: Date = .now) {
        var record = (request.fields.any as? [String: Any]) ?? [:]
        record["id"] = request.id
        record["ok"] = outcome.delivered
        record["status"] = outcome.rawValue
        record["finishedAt"] = ISO8601DateFormatter().string(from: date)
        prepare()
        let file = doneFolder.appending(path: "\(request.id).json")
        let temporary = doneFolder.appending(path: ".\(request.id).\(UUID().uuidString)")
        if let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes]),
           FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]),
           rename(temporary.path, file.path) != 0 {
            try? FileManager.default.removeItem(at: temporary)
        }
        try? FileManager.default.removeItem(at: request.claimed)
        prune(now: date)
    }

    func prune(now: Date) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        for file in (try? FileManager.default.contentsOfDirectory(at: doneFolder, includingPropertiesForKeys: Array(keys))) ?? [] {
            guard let written = try? file.resourceValues(forKeys: keys).contentModificationDate,
                  now.timeIntervalSince(written) > keepResults else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }
}
