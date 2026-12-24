import Foundation
import Darwin

public actor ODBCImport {
    fileprivate static let columnLimit = 2_048

    public enum Source: Sendable {
        case named(String)
        case file(URL)
    }

    public struct Table: Hashable, Sendable {
        public let catalog: String
        public let schema: String
        public let name: String
        public var title: String { [catalog, schema, name].filter { !$0.isEmpty }.joined(separator: ".") }
    }

    private let connection: ODBCConnection

    public init(source: Source, user: String = "", password: String = "") throws {
        connection = try ODBCConnection(source: source, user: user, password: password)
    }

    public static func sources() throws -> [String] {
        try ODBCEnvironment().names(using: "SQLDataSources")
    }

    static func fileDriver(_ data: Data) throws -> String {
        let utf16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        guard data.count <= 65_536, !utf16 || data.count.isMultiple(of: 2),
              let text = String(data: data, encoding: utf16 ? .utf16 : .utf8), !text.contains("\0") else {
            throw SigmaError.invalid("Не удалось прочитать файл источника ODBC.")
        }

        var inODBC = false
        var drivers: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let value = line.trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("[") { inODBC = value.lowercased() == "[odbc]"; continue }
            guard inODBC else { continue }
            let parts = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            if ["driver64", "setup", "setup64", "filedsn", "savefile"].contains(key) {
                throw SigmaError.invalid("В файле DSN обнаружен недопустимый параметр ODBC.")
            }
            if key == "driver" { drivers.append(parts[1].trimmingCharacters(in: .whitespaces)) }
        }
        guard drivers.count == 1, !drivers[0].isEmpty else {
            throw SigmaError.invalid("Укажите в файле DSN имя зарегистрированного драйвера ODBC.")
        }
        return drivers[0]
    }

    public func tables() throws -> [Table] {
        try connection.statement { statement in
            let tables: @convention(c) (Handle?, UnsafeRawPointer?, Int16, UnsafeRawPointer?, Int16,
                                         UnsafeRawPointer?, Int16, UnsafeRawPointer?, Int16) -> Int16
                = try statement.api.function("SQLTables")
            let status = "'TABLE','VIEW'".withCString { tables(statement.handle, nil, 0, nil, 0, nil, 0, $0, -3) }
            try statement.check(status, "получить список таблиц")
            var result: [Table] = []
            while try statement.next() {
                try Task.checkCancellation()
                let catalog = try statement.text(1) ?? ""
                let schema = try statement.text(2) ?? ""
                if let name = try statement.text(3), !name.isEmpty {
                    result.append(Table(catalog: catalog, schema: schema, name: name))
                }
            }
            return Array(Set(result)).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    public func fields(in table: Table) throws -> [String] {
        let name = try connection.tableName(table)
        return try connection.statement { statement in
            try statement.execute("SELECT * FROM \(name) WHERE 1 = 0")
            return try statement.columns().map(\.name)
        }
    }

    public func read(table: Table, fields: [String], condition: String = "") throws -> [Column] {
        guard (1...Self.columnLimit).contains(fields.count) else {
            throw SigmaError.invalid("Выберите от 1 до \(Self.columnLimit) полей.")
        }
        let filter = condition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !filter.contains(";"), !filter.utf8.contains(0) else {
            throw SigmaError.invalid("Укажите одно условие WHERE без точки с запятой.")
        }
        let words = filter.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        let expression = words.count == 2 && words[0].lowercased() == "where" ? String(words[1]) : filter
        let selected = try fields.map { try connection.quote($0) }.joined(separator: ", ")
        let name = try connection.tableName(table)
        let sql = "SELECT \(selected) FROM \(name)" + (expression.isEmpty ? "" : " WHERE \(expression)")
        return try connection.read(sql, cancellation: Task.checkCancellation)
    }

    static func readSession(_ query: String, connection request: ODBCSession.Connection,
                            cancellation: () throws -> Void) throws -> [Column] {
        try cancellation()
        let connection = try ODBCConnection(target: request.target)
        return try connection.read(query, cancellation: cancellation)
    }

    public static func append(_ columns: [Column], to sheet: inout Worksheet) throws {
        guard !columns.isEmpty else { return }
        let blank = sheet.isBlankForDesign
        let start = blank ? 0 : sheet.columns.compactMap { Int($0.id.dropFirst()) }.max() ?? 0
        guard (0...Self.columnLimit).contains(start), columns.count <= Self.columnLimit - start else {
            throw SigmaError.invalid("Для результата недостаточно свободных столбцов справа.")
        }
        let rowCount = max(blank ? 0 : sheet.rowCount, columns.map(\.values.count).max() ?? 0)
        let columnCount = (blank ? 0 : sheet.columns.count) + columns.count
        guard columnCount <= Self.columnLimit, rowCount <= WorkbookReading.maxCells / columnCount else {
            throw SigmaError.invalid("Превышен лимит ячеек листа. Уточните условие WHERE.")
        }
        if blank {
            sheet.columns.removeAll()
        }
        sheet.rowCount = rowCount
        for (index, var column) in columns.enumerated() {
            column.id = "C\(start + index + 1)"
            sheet.columns.append(column)
        }
        for index in sheet.columns.indices {
            let padding = sheet.rowCount - sheet.columns[index].values.count
            if padding > 0 { sheet.columns[index].values.append(contentsOf: repeatElement(.missing, count: padding)) }
        }
        if blank { sheet.dataRevision = UUID() }
    }
}

private typealias Handle = UnsafeMutableRawPointer
private enum HandleKind: Int16 { case environment = 1, connection, statement }

private func odbcString(_ bytes: [UInt8]) -> String {
    String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
}

private final class ODBCAPI {
    private let library: Handle
    private typealias Allocate = @convention(c) (Int16, Handle?, UnsafeMutablePointer<Handle?>) -> Int16
    private typealias Release = @convention(c) (Int16, Handle?) -> Int16

    init() throws {
        let locations = ["/opt/homebrew/lib/libodbc.2.dylib", "/usr/local/lib/libodbc.2.dylib",
                         "/opt/anaconda3/lib/libodbc.2.dylib", "/usr/lib/libiodbc.2.dylib"]
        guard let library = locations.lazy.compactMap({ dlopen($0, RTLD_NOW | RTLD_LOCAL) }).first else {
            throw SigmaError.invalid("Менеджер ODBC недоступен. Установите unixODBC и драйвер вашей базы.")
        }
        self.library = library
    }

    deinit { dlclose(library) }

    func function<T>(_ symbol: String) throws -> T {
        guard let address = dlsym(library, symbol) else {
            throw SigmaError.invalid("Менеджер ODBC не поддерживает \(symbol).")
        }
        return unsafeBitCast(address, to: T.self)
    }

    func allocate(_ kind: HandleKind, under parent: Handle? = nil) throws -> Handle {
        let allocate: Allocate = try function("SQLAllocHandle")
        var handle: Handle?
        let status = allocate(kind.rawValue, parent, &handle)
        guard status == 0 || status == 1, let handle else {
            throw SigmaError.invalid("Не удалось открыть объект ODBC (\(status)).")
        }
        return handle
    }

    func free(_ kind: HandleKind, _ handle: Handle) {
        if let release: Release = try? function("SQLFreeHandle") { _ = release(kind.rawValue, handle) }
    }

    func check(_ status: Int16, kind: HandleKind, handle: Handle, action: String) throws {
        guard status != 0, status != 1 else { return }
        // Diagnostic text from drivers can contain connection parameters.
        let diagnose: @convention(c) (Int16, Handle?, Int16, UnsafeMutableRawPointer?, UnsafeMutablePointer<Int32>?,
                                       UnsafeMutableRawPointer?, Int16, UnsafeMutablePointer<Int16>?) -> Int16
            = try function("SQLGetDiagRec")
        var state = [UInt8](repeating: 0, count: 6)
        var message = [UInt8](repeating: 0, count: 1)
        let diagnostic = diagnose(kind.rawValue, handle, 1, &state, nil, &message, 1, nil)
        let code = diagnostic == 0 || diagnostic == 1 ? odbcString(state) : String(status)
        throw SigmaError.invalid("Не удалось \(action). Код ODBC \(code).")
    }
}

private final class ODBCEnvironment {
    let api: ODBCAPI
    let handle: Handle

    init() throws {
        let api = try ODBCAPI()
        let set: @convention(c) (Handle?, Int32, Handle?, Int32) -> Int16 = try api.function("SQLSetEnvAttr")
        let handle = try api.allocate(.environment)
        do {
            try api.check(set(handle, 200, Handle(bitPattern: 3), 0),
                          kind: .environment, handle: handle, action: "инициализировать ODBC 3")
        } catch {
            api.free(.environment, handle)
            throw error
        }
        self.api = api
        self.handle = handle
    }

    deinit { api.free(.environment, handle) }

    func names(using symbol: String) throws -> [String] {
        let list: @convention(c) (Handle?, UInt16, UnsafeMutableRawPointer?, Int16, UnsafeMutablePointer<Int16>?,
                                   UnsafeMutableRawPointer?, Int16, UnsafeMutablePointer<Int16>?) -> Int16
            = try api.function(symbol)
        var names = Set<String>()
        var name = [UInt8](repeating: 0, count: 1024)
        var description = [UInt8](repeating: 0, count: 1024)
        var direction: UInt16 = 2 // SQL_FETCH_FIRST
        while true {
            let status = list(handle, direction, &name, 1024, nil, &description, 1024, nil)
            guard status != 100 else { return names.sorted() }
            try api.check(status, kind: .environment, handle: handle, action: "получить список ODBC")
            names.insert(odbcString(name))
            direction = 1 // SQL_FETCH_NEXT
        }
    }

    func checkFileSource(_ url: URL) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: 65_537) ?? Data()
        let driver = try ODBCImport.fileDriver(data)
        let installed = try names(using: "SQLDrivers")
        guard installed.contains(where: { $0.caseInsensitiveCompare(driver) == .orderedSame }) else {
            throw SigmaError.invalid("Укажите в файле DSN имя зарегистрированного драйвера ODBC.")
        }
    }
}

private final class ODBCConnection {
    private let environment: ODBCEnvironment
    private let handle: Handle
    private let delimiter: String
    private let qualifiesSchema: Bool
    private let catalogSeparator: String?
    private let catalogLocation: UInt16
    private let disconnect: @convention(c) (Handle?) -> Int16

    convenience init(source: ODBCImport.Source, user: String, password: String) throws {
        let target: ODBCSession.Target
        switch source {
        case .named(let name): target = .named(name, user: user, password: password)
        case .file(let url): target = .attributes([("FILEDSN", url.path), ("UID", user), ("PWD", password)],
                                                  file: url, driver: nil)
        }
        try self.init(target: target)
    }

    init(target: ODBCSession.Target) throws {
        let environment = try ODBCEnvironment()
        let api = environment.api
        let connect: @convention(c) (Handle?, UnsafeRawPointer?, Int16, UnsafeRawPointer?, Int16,
                                      UnsafeRawPointer?, Int16) -> Int16 = try api.function("SQLConnect")
        let connectFile: @convention(c) (Handle?, Handle?, UnsafeRawPointer?, Int16, UnsafeMutableRawPointer?,
                                          Int16, UnsafeMutablePointer<Int16>?, UInt16) -> Int16 = try api.function("SQLDriverConnect")
        let disconnect: @convention(c) (Handle?) -> Int16 = try api.function("SQLDisconnect")
        let set: @convention(c) (Handle?, Int32, Handle?, Int32) -> Int16 = try api.function("SQLSetConnectAttr")
        let info: @convention(c) (Handle?, UInt16, UnsafeMutableRawPointer?, Int16, UnsafeMutablePointer<Int16>?) -> Int16
            = try api.function("SQLGetInfo")
        try target.validate()
        let handle = try api.allocate(.connection, under: environment.handle)
        var connected = false
        do {
            _ = set(handle, 103, Handle(bitPattern: 15), 0) // SQL_ATTR_LOGIN_TIMEOUT
            _ = set(handle, 101, Handle(bitPattern: 1), 0) // SQL_MODE_READ_ONLY
            let status: Int16
            switch target {
            case .named(let input, let user, let password):
                status = input.withCString { name in
                    user.withCString { user in
                        password.withCString { connect(handle, name, -3, user, -3, $0, -3) }
                    }
                }
            case .attributes(let options, let file, let driver):
                if let file { try environment.checkFileSource(file) }
                if let driver {
                    let installed = try environment.names(using: "SQLDrivers")
                    guard installed.contains(where: { $0.caseInsensitiveCompare(driver) == .orderedSame }) else {
                        throw SigmaError.invalid("Укажите зарегистрированный драйвер ODBC.")
                    }
                }
                let text = options.map { ODBCSession.connectionAttribute($0.0, $0.1) }.joined()
                status = text.withCString { connectFile(handle, nil, $0, -3, nil, 0, nil, 0) }
            }
            try api.check(status, kind: .connection, handle: handle, action: "подключиться к источнику")
            connected = true
            var value = [UInt8](repeating: 0, count: 32)
            try api.check(info(handle, 29, &value, 32, nil), kind: .connection, handle: handle,
                          action: "получить правила SQL для имён")
            delimiter = odbcString(value).trimmingCharacters(in: .whitespaces)
            var schemaUsage: UInt32 = 1
            var catalogUsage: UInt32 = 0
            var location: UInt16 = 1
            _ = info(handle, 91, &schemaUsage, 0, nil) // SQL_SCHEMA_USAGE
            _ = info(handle, 92, &catalogUsage, 0, nil) // SQL_CATALOG_USAGE
            _ = info(handle, 114, &location, 0, nil) // SQL_CATALOG_LOCATION
            let separatorStatus = info(handle, 41, &value, 32, nil) // SQL_CATALOG_NAME_SEPARATOR
            qualifiesSchema = schemaUsage & 1 != 0
            catalogSeparator = catalogUsage & 1 != 0 && (separatorStatus == 0 || separatorStatus == 1) ? odbcString(value) : nil
            catalogLocation = location
        } catch {
            if connected { _ = disconnect(handle) }
            api.free(.connection, handle)
            throw error
        }
        self.environment = environment
        self.handle = handle
        self.disconnect = disconnect
    }

    deinit {
        _ = disconnect(handle)
        environment.api.free(.connection, handle)
    }

    func quote(_ identifier: String) throws -> String {
        guard !identifier.isEmpty, !identifier.utf8.contains(0) else {
            throw SigmaError.invalid("ODBC вернул недопустимое имя поля или таблицы.")
        }
        if delimiter.isEmpty {
            guard identifier.wholeMatch(of: #/[a-zA-Z_][a-zA-Z_0-9]*/#) != nil else {
                throw SigmaError.invalid("Драйвер ODBC не поддерживает экранирование этого имени.")
            }
            return identifier
        }
        let end = delimiter == "[" ? "]" : delimiter
        return delimiter + identifier.replacingOccurrences(of: end, with: end + end) + end
    }

    func tableName(_ table: ODBCImport.Table) throws -> String {
        let target = try [qualifiesSchema ? table.schema : "", table.name].filter { !$0.isEmpty }
            .map(quote).joined(separator: ".")
        guard let catalogSeparator, !table.catalog.isEmpty else { return target }
        let catalog = try quote(table.catalog)
        return catalogLocation == 2 ? target + catalogSeparator + catalog : catalog + catalogSeparator + target
    }

    func statement<T>(_ body: (ODBCStatement) throws -> T) throws -> T {
        let api = environment.api
        let handle = try api.allocate(.statement, under: handle)
        defer { api.free(.statement, handle) }
        return try body(ODBCStatement(api: api, handle: handle))
    }

    func read(_ query: String, cancellation: () throws -> Void) throws -> [Column] {
        try statement { statement in
            try cancellation()
            try statement.execute(query)
            var columns = try statement.columns()
            let rowLimit = WorkbookReading.maxCells / columns.count
            while try statement.next() {
                try cancellation()
                guard columns[0].values.count < rowLimit else {
                    throw SigmaError.invalid("Превышен лимит ячеек. Уточните условие WHERE.")
                }
                for index in columns.indices {
                    let number = UInt16(index + 1)
                    let value: Cell
                    switch columns[index].kind {
                    case .numeric:
                        value = try statement.number(number).map(Cell.number) ?? .missing
                    case .dateSerial:
                        if let text = try statement.text(number) {
                            guard let serial = WorksheetDates.parse(text) else {
                                throw SigmaError.invalid("ODBC вернул дату или время в неподдерживаемом формате.")
                            }
                            value = .number(serial)
                        } else { value = .missing }
                    case .text:
                        value = try statement.text(number).map { .text(String($0.prefix(80))) } ?? .missing
                    }
                    columns[index].values.append(value)
                }
            }
            try cancellation()
            return columns
        }
    }
}

private struct ODBCStatement {
    let api: ODBCAPI
    let handle: Handle
    private let fetch: @convention(c) (Handle?) -> Int16
    private let data: @convention(c) (Handle?, UInt16, Int16, UnsafeMutableRawPointer?, Int, UnsafeMutablePointer<Int>?) -> Int16

    init(api: ODBCAPI, handle: Handle) throws {
        self.api = api
        self.handle = handle
        fetch = try api.function("SQLFetch")
        data = try api.function("SQLGetData")
    }

    func check(_ status: Int16, _ action: String) throws {
        try api.check(status, kind: .statement, handle: handle, action: action)
    }

    func execute(_ sql: String) throws {
        let direct: @convention(c) (Handle?, UnsafeRawPointer?, Int32) -> Int16 = try api.function("SQLExecDirect")
        try check(sql.withCString { direct(handle, $0, -3) }, "выполнить запрос")
    }

    func next() throws -> Bool {
        let status = fetch(handle)
        if status == 100 { return false } // SQL_NO_DATA
        try check(status, "прочитать строку")
        return true
    }

    func text(_ index: UInt16) throws -> String? {
        var length = 0
        var buffer = [UInt8](repeating: 0, count: 1024)
        try check(data(handle, index, 1, &buffer, buffer.count, &length), "прочитать поле")
        return length == -1 ? nil : odbcString(buffer)
    }

    func number(_ index: UInt16) throws -> Double? {
        var length = 0
        var value = 0.0
        try check(data(handle, index, 8, &value, MemoryLayout<Double>.size, &length), "прочитать число")
        return length == -1 || !value.isFinite ? nil : value
    }

    func columns() throws -> [Column] {
        let countColumns: @convention(c) (Handle?, UnsafeMutablePointer<Int16>?) -> Int16 = try api.function("SQLNumResultCols")
        let describe: @convention(c) (Handle?, UInt16, UnsafeMutableRawPointer?, Int16, UnsafeMutablePointer<Int16>?,
                                       UnsafeMutablePointer<Int16>?, UnsafeMutablePointer<UInt>?,
                                       UnsafeMutablePointer<Int16>?, UnsafeMutablePointer<Int16>?) -> Int16
            = try api.function("SQLDescribeCol")
        let attribute: (@convention(c) (Handle?, UInt16, UInt16, UnsafeMutableRawPointer?, Int16,
                                         UnsafeMutablePointer<Int16>?, UnsafeMutablePointer<Int>?) -> Int16)?
            = try? api.function("SQLColAttribute")
        var count: Int16 = 0
        try check(countColumns(handle, &count), "получить число полей")
        guard (1...ODBCImport.columnLimit).contains(Int(count)) else {
            throw SigmaError.invalid("Запрос должен возвращать от 1 до \(ODBCImport.columnLimit) полей.")
        }
        return try (1...UInt16(count)).map { index in
            var name = [UInt8](repeating: 0, count: 1024)
            var type: Int16 = 0
            var length: Int16 = 0
            // SQLDescribeCol reports the byte length without the terminating NUL.
            func describeField() throws -> Int16 {
                let capacity = Int16(name.count)
                let status = describe(handle, index, &name, capacity, &length, &type, nil, nil, nil)
                try check(status, "получить тип поля")
                return status
            }
            var nameStatus = try describeField()
            if Int(length) >= name.count, length < Int16.max {
                name = [UInt8](repeating: 0, count: Int(length) + 1)
                nameStatus = try describeField()
            }
            // Some drivers wrap the Int16 length for very long aliases but still report truncation.
            guard length >= 0, Int(length) < name.count,
                  nameStatus == 0 || (Int(length) < name.count - 1 && name.firstIndex(of: 0) == Int(length)) else {
                throw SigmaError.invalid("Слишком длинное имя поля ODBC. Задайте более короткий псевдоним в запросе.")
            }
            let date: Column.DateDisplay?
            switch type {
            case 91: date = .date
            case 92: date = .time
            case 9, 11, 93: date = .dateTime
            case 10: date = .time
            default: date = nil
            }
            var nativeType = [UInt8](repeating: 0, count: 128)
            let status = attribute?(handle, index, 14, &nativeType, 128, nil, nil) // SQL_DESC_TYPE_NAME
            let boolean = (status == 0 || status == 1) && ["BOOL", "BOOLEAN"].contains(odbcString(nativeType).uppercased())
            let numeric = boolean || [-7, -6, -5, 2, 3, 4, 5, 6, 7, 8].contains(Int(type))
            return Column(id: "C\(index)", name: odbcString(name),
                          kind: date != nil ? .dateSerial : numeric ? .numeric : .text, values: [], dateDisplay: date)
        }
    }
}
