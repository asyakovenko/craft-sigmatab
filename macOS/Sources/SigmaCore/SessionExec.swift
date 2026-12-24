import Foundation

enum SessionExec {
    static let macroLimit = "Макросы Minitab (.MAC) не поддерживаются. Для Exec выберите сценарий .MTB с командами сессии."

    static func localURL(_ path: String, relativeTo directory: URL) -> URL {
        let normalized = (path.replacingOccurrences(of: "\\", with: "/") as NSString).expandingTildeInPath
        let base = URL(fileURLWithPath: directory.path, isDirectory: true)
        return URL(fileURLWithPath: normalized, relativeTo: base).standardizedFileURL
    }

    static func read(_ path: String, relativeTo directory: URL) throws -> (URL, String) {
        guard !path.isEmpty, !path.contains("\0") else { throw SigmaError.invalid("Укажите имя файла Exec.") }
        var url = localURL(path, relativeTo: directory)
        if url.pathExtension.lowercased() == "mac" { throw SigmaError.invalid(macroLimit) }
        if url.pathExtension.isEmpty {
            let uppercase = url.appendingPathExtension("MTB")
            url = FileManager.default.fileExists(atPath: uppercase.path) ? uppercase : url.appendingPathExtension("mtb")
        }
        guard url.pathExtension.lowercased() == "mtb",
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw SigmaError.invalid("Файл Exec «\(url.lastPathComponent)» не найден или недоступен.")
        }
        let data = try WorkbookReading.fileData(url)
        let decoded: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            // Foundation silently drops a trailing half code unit. Never execute a truncated script.
            decoded = data.count.isMultiple(of: 2) ? String(data: data, encoding: .utf16) : nil
        } else {
            decoded = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
        }
        guard var text = decoded, !text.contains("\0") else {
            throw SigmaError.invalid("Файл «\(url.lastPathComponent)» должен содержать текст команд Minitab.")
        }
        if text.first == "\u{FEFF}" { text.removeFirst() }
        if text.last == "\u{1A}" { text.removeLast() }
        return (url, text)
    }
}
