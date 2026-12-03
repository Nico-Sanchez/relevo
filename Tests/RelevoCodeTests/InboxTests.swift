import Foundation
import Testing
@testable import RelevoCode
@testable import RelevoCodeApp

@Suite struct SessionLinkTests {
    @Test func readsAnOpenLinkAndStillReadsNewOnes() throws {
        #expect(try SessionLink(URL(string: "relevo-code://open?session=41c5c4be-48f2")!) == .open(sessionID: "41c5c4be-48f2"))
        #expect(try SessionLink(URL(string: "relevo-code://new?account=~/.claude&folder=/tmp")!) == .new(NewSessionLink(accountID: "~/.claude", folder: "/tmp", prompt: "")))
    }

    @Test func refusesAnOpenLinkWithoutAPlainSessionID() {
        #expect(throws: NewSessionLink.Problem.missingSession) { try SessionLink(URL(string: "relevo-code://open")!) }
        #expect(throws: NewSessionLink.Problem.missingSession) { try SessionLink(URL(string: "relevo-code://open?session=")!) }
        #expect(throws: NewSessionLink.Problem.unknownSession("../x")) { try SessionLink(URL(string: "relevo-code://open?session=..%2Fx")!) }
        #expect(throws: NewSessionLink.Problem.notNewSessionLink) { try SessionLink(URL(string: "relevo-code://send?session=a")!) }
    }
}

struct InboxFolder {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    func write(_ name: String, _ object: Any, age: TimeInterval = 0) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let file = url.appending(path: name)
        try JSONSerialization.data(withJSONObject: object).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-age)], ofItemAtPath: file.path)
    }

    func result(_ id: String) throws -> [String: Any] {
        let data = try Data(contentsOf: url.appending(path: "done/\(id).json"))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

@Suite struct InboxTests {
    @Test func takesEachRequestOnceAndEchoesItBackWithTheOutcome() throws {
        let folder = InboxFolder()
        defer { folder.remove() }
        let inbox = Inbox(folder: folder.url)
        try folder.write("1-a.json", ["session": "s1", "text": "hola", "label": "Respuesta"])
        try folder.write("2-b.json", ["session": "s1", "text": "  "])
        try folder.write("3-c.json.tmp", ["session": "s1", "text": "half written"])

        let taken = inbox.take()
        inbox.finish(taken[0], .queued, at: Date(timeIntervalSince1970: 1_796_000_000))

        #expect(taken.map(\.id) == ["1-a", "2-b"])
        #expect(taken.map(\.message) == [InboxMessage(session: "s1", text: "hola"), nil])
        #expect(inbox.take().isEmpty)
        let done = try folder.result("1-a")
        #expect(done["label"] as? String == "Respuesta")
        #expect(done["ok"] as? Bool == true)
        #expect(done["status"] as? String == "queued")
        #expect(done["finishedAt"] as? String == "2026-11-30T00:53:20Z")
        #expect(!FileManager.default.fileExists(atPath: folder.url.appending(path: "claimed/1-a.json").path))
        #expect(FileManager.default.fileExists(atPath: folder.url.appending(path: "claimed/2-b.json").path))
    }

    @Test func aRequestLeftTooLongIsExpired() throws {
        let folder = InboxFolder()
        defer { folder.remove() }
        try folder.write("old.json", ["session": "s1", "text": "hola"], age: 600)
        try folder.write("new.json", ["session": "s1", "text": "hola"], age: 5)

        #expect(Inbox(folder: folder.url).take().map(\.isExpired) == [false, true])
    }

    @Test func resultsOlderThanADayAreDropped() throws {
        let folder = InboxFolder()
        defer { folder.remove() }
        let inbox = Inbox(folder: folder.url)
        try folder.write("old.json", ["session": "s1", "text": "hola"])
        try folder.write("new.json", ["session": "s1", "text": "hola"])
        let taken = inbox.take()
        inbox.finish(taken[1], .delivered, at: Date.now.addingTimeInterval(-2 * 86_400))
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-2 * 86_400)], ofItemAtPath: folder.url.appending(path: "done/old.json").path)

        inbox.finish(taken[0], .delivered)

        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.appending(path: "done").path) == ["new.json"])
    }
}

@MainActor
@Suite struct InboxDeliveryTests {
    let folder = InboxFolder()
    let work = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    func model() throws -> AppModel {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let model = AppModel(defaults: UserDefaults(suiteName: "relevo-tests-\(UUID().uuidString)")!)
        model.accounts = [ClaudeAccount(configDirectory: work.appending(path: "account"))]
        model.inbox = Inbox(folder: folder.url)
        model.executable = URL(filePath: "/usr/bin/false")
        model.pullRequestSource = { _, _ in StubSource(nil) }
        return model
    }

    func quietClaude() throws -> URL {
        let cli = work.appending(path: "claude")
        try "#!/bin/sh\nexec /bin/cat > /dev/null\n".write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        return cli
    }

    func session(_ id: String, executable: URL?) -> Session {
        Session(configuration: SessionConfiguration(directory: work, resume: id), accountName: "Ana", executable: executable, dormant: true)
    }

    @Test func deliversToTheOpenSessionItNamesAndSaysWhatHappened() throws {
        defer { [folder.url, work].forEach { try? FileManager.default.removeItem(at: $0) } }
        let model = try model()
        let open = session("cli-1", executable: try quietClaude())
        let broken = session("cli-2", executable: nil)
        model.sessions = [open, broken]
        try folder.write("1.json", ["session": "cli-1", "text": "Arreglá el CI"])
        try folder.write("2.json", ["session": "cli-1", "text": "y avisame"])
        try folder.write("3.json", ["session": "cli-9", "text": "x"])
        try folder.write("4.json", ["session": "cli-2", "text": "x"])
        try folder.write("5.json", ["session": "cli-1", "text": "tarde"], age: 600)

        model.readInbox()

        #expect(open.items.compactMap { if case .user(let text) = $0.kind { text } else { nil } } == ["Arreglá el CI", "y avisame"])
        #expect(open.status == .working)
        #expect(try ["1", "2", "3", "4", "5"].map { try folder.result($0)["status"] as? String } == ["delivered", "queued", "notOpen", "ended", "expired"])
        open.stop()
    }

    @Test func anOpenLinkShowsTheSessionItAlreadyHasOrReopensItFromRecent() throws {
        defer { [folder.url, work].forEach { try? FileManager.default.removeItem(at: $0) } }
        let model = try model()
        let open = session("cli-1", executable: nil)
        model.sessions = [open]
        model.recent = [PastSession(id: "cli-2", file: work.appending(path: "cli-2.jsonl"), directory: work, title: "Old", lastActivity: .now, branch: nil)]
        let window = WindowModel(app: model, accountID: model.accounts[0].id)

        window.show(link: URL(string: "relevo-code://open?session=cli-1")!)
        #expect(window.selection == .open(open.id))
        #expect(window.linkProblem == nil)

        let reopened = try model.openLink(URL(string: "relevo-code://open?session=cli-2")!)
        #expect(reopened.sessionID == "cli-2")
        #expect(reopened.status == .dormant)
        #expect(model.sessions.count == 2)

        #expect(throws: NewSessionLink.Problem.unknownSession("cli-3")) {
            try model.openLink(URL(string: "relevo-code://open?session=cli-3")!)
        }
        model.close(reopened)
    }
}
