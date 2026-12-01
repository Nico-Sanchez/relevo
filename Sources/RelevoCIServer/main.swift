import Foundation
import RelevoCI

let environment = ProcessInfo.processInfo.environment
let interval = max(15, TimeInterval(environment["RELEVO_CI_INTERVAL"] ?? "") ?? 60)

func logins(_ variable: String) -> Set<String> {
    Set((environment[variable] ?? "").split(separator: ",").map {
        $0.trimmingCharacters(in: .whitespaces)
    }.filter { !$0.isEmpty })
}

let output = NSLock()
let server = Server(
    source: GitHubCLI(directory: URL(filePath: FileManager.default.currentDirectoryPath)),
    ignoredAuthors: logins("RELEVO_CI_IGNORE_AUTHORS"),
    trustedAuthors: logins("RELEVO_CI_TRUSTED_AUTHORS"),
    send: { data in
        output.withLock { FileHandle.standardOutput.write(data) }
    },
    log: { message in
        FileHandle.standardError.write(Data("relevo-ci: \(message)\n".utf8))
    },
    startWatching: { server in
        Thread.detachNewThread {
            while true {
                server.poll()
                Thread.sleep(forTimeInterval: interval)
            }
        }
    }
)

while let line = readLine() {
    server.receive(line)
}
