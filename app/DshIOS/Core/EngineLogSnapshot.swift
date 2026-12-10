import Foundation
import JavaScriptCore

/// Old logs can contain unmasked values. Use the bundled engine's filter even when the engine failed to start.
enum EngineLogSnapshot {
    static let filter = Bundle.main.url(forResource: "log-privacy", withExtension: "cjs", subdirectory: "nodejs-project/runtime")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    static func read(_ file: URL, limit: Int, filter: String? = filter) -> String {
        guard let filter, let js = JSContext(), let handle = try? FileHandle(forReadingFrom: file) else { return "" }
        defer { try? handle.close() }
        js.evaluateScript(filter)
        guard let redactor = js.objectForKeyedSubscript("createLogRedactor")?.call(withArguments: []), js.exception == nil else { return "" }
        var tail = Data()
        func append(_ method: String, _ arguments: [Any]) -> Bool {
            guard let value = redactor.invokeMethod(method, withArguments: arguments), js.exception == nil,
                  value.isString, let text = value.toString() else { return false }
            tail.append(contentsOf: text.utf8)
            if tail.count > limit { tail.removeFirst(tail.count - limit) }
            return true
        }

        // Read from the start so a partial key or a multiline PEM crossing the preview boundary stays private.
        // Only retain the tail. Fix the end at open time even if the engine is continuously writing.
        do {
            var remaining = try handle.seekToEnd()
            try handle.seek(toOffset: 0)
            var pending = Data()
            while remaining > 0 {
                guard let chunk = try handle.read(upToCount: Int(min(65536, remaining))), !chunk.isEmpty else { break }
                remaining -= UInt64(chunk.count)
                pending.append(chunk)
                // Break at a newline to keep UTF-8 scalars intact. The filter omits oversized lines.
                if let newline = pending.lastIndex(of: 10) {
                    guard append("write", [String(decoding: pending[...newline], as: UTF8.self)]) else { return "" }
                    pending = Data(pending.suffix(from: pending.index(after: newline)))
                } else if pending.count > 65536 {
                    var cut = pending.endIndex - 3
                    while cut > pending.startIndex, pending[cut] & 0xc0 == 0x80 { cut -= 1 }
                    guard append("write", [String(decoding: pending[..<cut], as: UTF8.self)]) else { return "" }
                    pending = Data(pending[cut...])
                }
            }
            guard append("write", [String(decoding: pending, as: UTF8.self)]), append("finish", []) else { return "" }
        } catch { return "" }
        return String(decoding: tail.drop(while: { $0 & 0xc0 == 0x80 }), as: UTF8.self)
    }

    static func export(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("engine-\(UUID().uuidString).log")
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }
}
