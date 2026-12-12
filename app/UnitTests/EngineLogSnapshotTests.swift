import Foundation

@main struct EngineLogSnapshotTests {
    static func main() throws {
        let filter = try String(contentsOfFile: "engine/runtime/log-privacy.cjs", encoding: .utf8)
        let input = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: input) }
        let start = "OUTSIDE THE PREVIEW\n" + String(repeating: "ordinary line\n", count: 8000)
        let privateLines = "-----BEGIN PRIVATE KEY-----\n" + String(repeating: "SYNTHETIC-SECRET\n", count: 9000)
        let end = "-----END PRIVATE KEY-----\nAuthorization: Bearer SYNTHETIC-SECRET\n看到这一行 ✓\n"
        try (start + privateLines + end).write(to: input, atomically: true, encoding: .utf8)
        for limit in [32_000, 96_000] {
            let preview = EngineLogSnapshot.read(input, limit: limit, filter: filter)
            precondition(!preview.isEmpty && preview.utf8.count <= limit)
            precondition(!preview.contains("SYNTHETIC-SECRET") && !preview.contains("OUTSIDE THE PREVIEW"))
            precondition(preview.hasSuffix("看到这一行 ✓\n"))
            let file = try EngineLogSnapshot.export(preview)
            defer { try? FileManager.default.removeItem(at: file) }
            let actual = try Data(contentsOf: file)
            precondition(actual == Data(preview.utf8))
        }
        precondition(EngineLogSnapshot.read(input, limit: 32000, filter: nil).isEmpty)
        print("EngineLogSnapshotTests: both preview limits redact legacy data and export identical UTF-8 bytes")
    }
}
