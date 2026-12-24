import AppKit
import SigmaCore
import UniformTypeIdentifiers

enum ExternalDataSource: Sendable {
    struct Sheet: Identifiable {
        let id: Int
        let name: String
    }

    case excel(ExcelWorkbook)
    case workbook(Workbook)

    static let textExtensions = ["csv", "tsv", "txt", "dat"]
    private static let extensions = ["xlsx", "mwx", "mtw", "mpx", "mpj", "sigmatab"] + textExtensions

    var sheets: [Sheet] {
        switch self {
        case .excel(let file): file.sheets.map { Sheet(id: $0.id, name: $0.name) }
        case .workbook(let file): file.sheets.map { Sheet(id: $0.id, name: $0.name) }
        }
    }

    func columns(sheetID: Int, item: String) throws -> [Column] {
        switch self {
        case .excel(let file):
            return try ExternalDataTransfer.columns(in: file, sheetID: sheetID, item: item)
        case .workbook(let file):
            guard let sheet = file.sheets.first(where: { $0.id == sheetID }) else {
                throw SigmaError.invalid("Лист источника отсутствует.")
            }
            return try ExternalDataTransfer.columns(in: sheet, item: item)
        }
    }

    @MainActor
    static func chooseFile() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Выбрать источник внешних данных"
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func read(_ url: URL, options: DelimitedWorkbook.Options) throws -> Self {
        guard url.isFileURL, extensions.contains(url.pathExtension.lowercased()) else {
            throw SigmaError.invalid("Выберите поддерживаемый файл внешних данных.")
        }
        return try RepositoryFile.read(url, coordinated: true) { file in
            let name = file.deletingPathExtension().lastPathComponent
            let suffix = file.pathExtension.lowercased()
            switch suffix {
            case "xlsx":
                return .excel(try ExcelWorkbook(data: WorkbookReading.fileData(file), name: name))
            case _ where textExtensions.contains(suffix):
                var text = options
                text.hasHeaders = false
                text.skipBlankRows = false
                text.padShortRows = true
                return .workbook(try DelimitedWorkbook.read(WorkbookReading.fileData(file), name: name,
                                                            tabSeparated: suffix == "tsv", options: text))
            case "sigmatab":
                return .workbook(try WorkbookReading.openProject(file).workbook)
            default:
                return .workbook(try WorkbookReading.read(file))
            }
        }
    }
}
