import Foundation
import Testing
@testable import RelevoCode

@Suite struct GitDiffTests {
    @Test func parsesModifiedAddedDeletedRenamedAndBinaryFiles() {
        let diff = """
            diff --git a/Sources/App.swift b/Sources/App.swift
            index 1111111..2222222 100644
            --- a/Sources/App.swift
            +++ b/Sources/App.swift
            @@ -3,3 +3,4 @@ struct App {
                 let a = 1
            -    let b = 2
            +    let b = 3
            +    let c = 4
                 let d = 5
            \\ No newline at end of file
            @@ -20 +21 @@
            -old
            +new
            diff --git a/README.md b/README.md
            new file mode 100644
            --- /dev/null
            +++ b/README.md
            @@ -0,0 +1,2 @@
            +# Title
            +Body
            diff --git a/gone.txt b/gone.txt
            deleted file mode 100644
            --- a/gone.txt
            +++ /dev/null
            @@ -1 +0,0 @@
            -bye
            diff --git a/old/name.swift b/new/name.swift
            similarity index 100%
            rename from old/name.swift
            rename to new/name.swift
            diff --git a/logo.png b/logo.png
            Binary files a/logo.png and b/logo.png differ
            """

        let files = GitDiff.parse(diff)

        #expect(files.map(\.path) == ["Sources/App.swift", "README.md", "gone.txt", "new/name.swift", "logo.png"])
        #expect(files.map(\.change) == [.modified, .added, .deleted, .renamed, .modified])
        #expect(files[0].hunks.map(\.oldStart) == [3, 20])
        #expect(files[0].hunks.map(\.newStart) == [3, 21])
        #expect(files[0].hunks[0].lines == ["     let a = 1", "-    let b = 2", "+    let b = 3", "+    let c = 4", "     let d = 5"])
        #expect(files[0].additions == 3)
        #expect(files[0].deletions == 2)
        #expect(files[1].additions == 2)
        #expect(files[3].oldPath == "old/name.swift")
        #expect(files[3].hunks.isEmpty)
        #expect(files[4].isBinary)
    }

    @Test func readsUncommittedAndBranchChangesOfARealRepository() throws {
        let repository = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: repository) }
        let git = Git(directory: repository, environment: [:])
        func commit(_ message: String) throws {
            _ = try git.run(["-c", "user.name=t", "-c", "user.email=t@localhost", "-c", "commit.gpgsign=false", "commit", "-qam", message])
        }
        _ = try git.run(["init", "-q", "-b", "main"])
        try "one\ntwo\n".write(to: repository.appending(path: "a.txt"), atomically: true, encoding: .utf8)
        _ = try git.run(["add", "a.txt"])
        try commit("init")
        _ = try git.run(["switch", "-q", "-c", "feature"])
        try "one\nTWO\n".write(to: repository.appending(path: "a.txt"), atomically: true, encoding: .utf8)
        try commit("change two")
        try "one\nTWO\nthree\n".write(to: repository.appending(path: "a.txt"), atomically: true, encoding: .utf8)
        try "new\n".write(to: repository.appending(path: "b.txt"), atomically: true, encoding: .utf8)

        let uncommitted = try GitDiff.load(in: repository, scope: .uncommitted, environment: [:])
        #expect(uncommitted.files.map(\.path) == ["a.txt", "b.txt"])
        #expect(uncommitted.files[0].hunks.flatMap(\.lines).filter { $0.hasPrefix("+") || $0.hasPrefix("-") } == ["+three"])
        #expect(uncommitted.files[1].change == .added)
        #expect(uncommitted.files[1].hunks.first?.lines == ["+new"])
        #expect(uncommitted.base == nil)

        let branch = try GitDiff.load(in: repository, scope: .branch, environment: [:])
        #expect(branch.base == "main")
        #expect(branch.files[0].hunks.flatMap(\.lines).filter { $0.hasPrefix("+") || $0.hasPrefix("-") } == ["-two", "+TWO", "+three"])
    }

    @Test func runsNothingTheRepositoryConfigures() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let markers = root.appending(path: "markers")
        try FileManager.default.createDirectory(at: markers, withIntermediateDirectories: true)
        func leaving(_ marker: String) -> String { "sh -c 'touch \(markers.path)/\(marker); cat'" }
        let environment = try isolatedEnvironment(in: root)
        let inner = root.appending(path: "inner")
        let repository = root.appending(path: "repository")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        let git = Git(directory: repository, environment: environment)
        let submodule = Git(directory: repository.appending(path: "inner"), environment: environment)
        func commit(_ git: Git) throws {
            _ = try git.run(["-c", "user.name=t", "-c", "user.email=t@localhost", "commit", "-qm", "commit"])
        }

        let source = Git(directory: inner, environment: environment)
        _ = try source.run(["init", "-q", "-b", "main"])
        try "x\n".write(to: inner.appending(path: "x.txt"), atomically: true, encoding: .utf8)
        try "x.txt filter=nested\n".write(to: inner.appending(path: ".gitattributes"), atomically: true, encoding: .utf8)
        _ = try source.run(["add", "."])
        try commit(source)
        _ = try git.run(["init", "-q", "-b", "main"])
        try "a\n".write(to: repository.appending(path: "a.txt"), atomically: true, encoding: .utf8)
        try "b\n".write(to: repository.appending(path: "b.txt"), atomically: true, encoding: .utf8)
        try "a.txt filter=hostile diff=hostile\nb.txt filter=a=b\n".write(to: repository.appending(path: ".gitattributes"), atomically: true, encoding: .utf8)
        _ = try git.run(["add", "."])
        _ = try git.run(["-c", "protocol.file.allow=always", "submodule", "add", "-q", "../inner", "inner"])
        try commit(git)

        _ = try git.run(["config", "core.fsmonitor", "touch \(markers.path)/fsmonitor; true"])
        _ = try git.run(["config", "filter.hostile.clean", leaving("clean")])
        _ = try git.run(["config", "filter.a=b.clean", leaving("clean-with-equals")])
        _ = try git.run(["config", "diff.hostile.textconv", leaving("textconv")])
        _ = try git.run(["config", "diff.external", leaving("external")])
        _ = try git.run(["config", "diff.submodule", "diff"])
        _ = try submodule.run(["config", "filter.nested.clean", leaving("submodule-clean")])
        try "a\nchanged\n".write(to: repository.appending(path: "a.txt"), atomically: true, encoding: .utf8)
        try "b\nchanged\n".write(to: repository.appending(path: "b.txt"), atomically: true, encoding: .utf8)
        try "x\nchanged\n".write(to: repository.appending(path: "inner/x.txt"), atomically: true, encoding: .utf8)

        for scope in DiffScope.allCases {
            let result = try GitDiff.load(in: repository, scope: scope, environment: environment)
            #expect(result.files.map(\.path) == ["a.txt", "b.txt"])
        }
        let ran = try FileManager.default.contentsOfDirectory(atPath: markers.path)
        #expect(ran.sorted() == [])
    }

    @Test func keepsTheFiltersOfThePersonsOwnConfig() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = root.appending(path: "ran")
        let environment = try isolatedEnvironment(in: root, global: "[filter \"lfs\"]\n\tclean = \"sh -c 'touch \(marker.path); cat'\"\n")
        let repository = root.appending(path: "repository")
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        let git = Git(directory: repository, environment: environment)
        _ = try git.run(["init", "-q", "-b", "main"])
        try "big.bin filter=lfs\n".write(to: repository.appending(path: ".gitattributes"), atomically: true, encoding: .utf8)
        try "one\n".write(to: repository.appending(path: "big.bin"), atomically: true, encoding: .utf8)
        _ = try git.run(["add", "."])
        _ = try git.run(["-c", "user.name=t", "-c", "user.email=t@localhost", "commit", "-qm", "init"])
        try FileManager.default.removeItem(at: marker)
        try "two\n".write(to: repository.appending(path: "big.bin"), atomically: true, encoding: .utf8)

        _ = try GitDiff.load(in: repository, scope: .uncommitted, environment: environment)

        #expect(FileManager.default.fileExists(atPath: marker.path))
    }

    func isolatedEnvironment(in root: URL, global: String = "") throws -> [String: String] {
        let file = root.appending(path: "gitconfig")
        try global.write(to: file, atomically: true, encoding: .utf8)
        return ProcessInfo.processInfo.environment.merging(["GIT_CONFIG_GLOBAL": file.path, "GIT_CONFIG_NOSYSTEM": "1"]) { $1 }
    }

    @Test func recognisesAFolderThatIsNotARepository() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try "notes\n".write(to: folder.appending(path: "notes.txt"), atomically: true, encoding: .utf8)

        #expect(!GitDiff.isRepository(folder))
        for scope in DiffScope.allCases {
            #expect(throws: NotAGitRepository.self) { try GitDiff.load(in: folder, scope: scope, environment: [:]) }
        }

        _ = try Git(directory: folder, environment: [:]).run(["init", "-q"])
        #expect(GitDiff.isRepository(folder))
    }

    @Test func knowsWhetherAFolderIsInsideARepository() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let nested = folder.appending(path: "Sources/App")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        #expect(!GitDiff.isRepository(nested))

        try FileManager.default.createDirectory(at: folder.appending(path: ".git"), withIntermediateDirectories: true)
        #expect(GitDiff.isRepository(folder))
        #expect(GitDiff.isRepository(nested))
    }
}
