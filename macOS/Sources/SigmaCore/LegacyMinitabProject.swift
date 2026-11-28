import Foundation

enum LegacyMinitabProject {
    private struct Reference {
        let range: Range<Int>
        let key: UInt32
    }

    static func read(_ data: Data, name: String) throws -> Workbook {
        try read(MinitabCompoundStorage(data), name: name, worksheetPath: nil)
    }

    static func read(_ source: MinitabCompoundStorage, name: String, worksheetPath: String?) throws -> Workbook {
        let invalid = LegacyMinitabFormat.invalid
        let inner = try MinitabCompoundStorage(LegacyMinitabCompression.expand(source.read("compressed/data")))
        let key = try inner.read("shared/key")
        guard key.count.isMultiple(of: 8) else { throw invalid }
        var objects: [UInt32: Int] = [:]
        for offset in stride(from: 0, to: key.count, by: 8) {
            let address = try key.legacyInteger(UInt32.self, at: offset)
            let index = try key.legacyWord(offset + 4)
            guard index > 0, objects.updateValue(index, forKey: address) == nil else { throw invalid }
        }
        func object(_ ref: Reference) throws -> Data {
            guard let index = objects[ref.key] else { throw invalid }
            let bytes = try inner.read("shared/object\(index)")
            guard try bytes.legacyWord(0) == bytes.count, try bytes.legacyWord(8) == 1 else { throw invalid }
            return bytes
        }
        func variable(_ reference: Reference) throws -> (number: Int, body: Data) {
            let bytes = try object(reference)
            let bodies = try references(in: bytes, named: "CmWorksheetVarBody")
            guard bodies.count == 1, let body = bodies.first else { throw invalid }
            return (try bytes.legacyWord(body.range.lowerBound - 4), try object(body))
        }
        let paths: [String]
        if let worksheetPath {
            paths = [worksheetPath]
        } else {
            var records: [Int: String] = [:]
            for path in source.paths {
                guard let match = path.wholeMatch(of: #/worksheets\/stream([0-9]+)\/worksheetdata(?:17|16|present)/#),
                      let number = Int(match.1) else { continue }
                if path.hasSuffix("17") || records[number] == nil {
                    records[number] = path
                }
            }
            paths = records.sorted(by: { $0.key < $1.key }).map(\.value)
        }
        guard !paths.isEmpty else { throw invalid }
        var sheets: [Worksheet] = []
        var unhandled: [String] = []
        var budget = WorkbookReading.maxCells
        for path in paths {
            let bytes = try source.read(path)
            guard try bytes.legacyWord(0) == bytes.count, try bytes.legacyWord(8) == 1,
                  try bytes.legacySlice(16, count: 4) == Data("WORK".utf8) else { throw invalid }
            // Standalone MTW records store the writer's source path here.
            let title = worksheetPath == nil ? try string(in: bytes, at: 24).text : name
            let selected = try variableList(in: bytes, named: "CmColumnVar", limit: 2_048)
            var columns: [Column] = []
            var ids = Set<Int>()
            var rows = 0
            let allowedRows = budget / max(1, selected.count)
            for reference in selected {
                let (number, body) = try variable(reference)
                guard (1...2_048).contains(number), ids.insert(number).inserted else { throw invalid }
                let column = try values(in: body, id: "C\(number)", limit: allowedRows)
                rows = max(rows, column.values.count)
                columns.append(column)
            }
            budget -= rows * max(1, columns.count)
            for index in columns.indices {
                columns[index].values += Array(repeating: .missing, count: rows - columns[index].values.count)
            }
            var sheet = Worksheet(id: sheets.count, name: title.isEmpty ? "Лист \(sheets.count + 1)" : title,
                                  rowCount: rows, columns: columns)
            let stored = try variableList(in: bytes, named: "CmConstantVar", limit: 1_000)
            var constants: [Int: Worksheet.StoredConstant] = [:]
            for reference in stored {
                let (number, body) = try variable(reference)
                guard (1...1_000).contains(number), constants[number] == nil else { throw invalid }
                let id = "K\(number)"
                let scalar = try values(in: body, id: id, limit: 1)
                let name = scalar.name == id ? nil : scalar.name
                let cell = scalar.values.first ?? .missing
                constants[number] = Worksheet.StoredConstant(value: cell.number,
                    text: scalar.kind == .text ? cell.editingText : nil, name: name)
            }
            if !constants.isEmpty { sheet.constants = constants }
            // The DOE flag follows the column, constant and matrix lists.
            if let finalVariable = stored.last ?? selected.last {
                let matrixList = finalVariable.range.upperBound + (stored.isEmpty ? 4 : 0)
                if (try? bytes.legacyWord(matrixList)) == 0,
                   (try? bytes.legacyInteger(UInt8.self, at: matrixList + 4)) == 1 {
                    let design = try? layout(in: bytes, at: matrixList + 5, columns: columns)
                    sheet.factorialLayout = design?.factorial
                    sheet.responseSurfacePlan = design?.surface
                    if design == nil {
                        unhandled.append("\(sheet.name): план эксперимента (DOE)")
                    }
                }
            }
            sheets.append(sheet)
        }
        if worksheetPath != nil {
            return Workbook(name: name, sheets: sheets, unhandled: unhandled)
        }
        let history = (try? LegacyMinitabCompression.expand(source.read("ui/history")))
            .flatMap { String(data: $0, encoding: .utf16LittleEndian) }
            .map { $0.components(separatedBy: .newlines).filter { !$0.isEmpty } } ?? []
        unhandled.append("Результаты, графики и объекты старого проекта доступны в исходном MPJ.")
        var workbook = Workbook(name: name, sheets: sheets, historyEntries: history.count, unhandled: unhandled)
        workbook.minitabHistory = history.isEmpty ? nil : history
        return workbook
    }

    private static func variableList(in data: Data, named type: String, limit: Int) throws -> [Reference] {
        let items = try references(in: data, named: type)
        if let first = items.first {
            guard items.count <= limit, items.count == (try data.legacyWord(first.range.lowerBound - 4)),
                  zip(items, items.dropFirst()).allSatisfy({ $0.range.upperBound == $1.range.lowerBound }) else {
                throw LegacyMinitabFormat.invalid
            }
        }
        return items
    }

    private static func references(in data: Data, named type: String) throws -> [Reference] {
        var matches: [Reference] = []
        let name = Data((type + "\0").utf8)
        var start = data.startIndex
        while let match = data.range(of: name, in: start..<data.endIndex) {
            let marker = match.lowerBound - 16
            if marker >= 0, try data.legacySlice(marker, count: 4) == Data("ADDR".utf8),
               try data.legacyWord(marker + 12) == name.count {
                let key = try data.legacyInteger(UInt32.self, at: marker + 4)
                matches.append(Reference(range: marker..<match.upperBound, key: key))
            }
            start = match.upperBound
        }
        return matches
    }

    private static func recordEnd(_ data: Data, at start: Int, minimum: Int = 12) throws -> Int {
        let length = try data.legacyWord(start)
        guard length >= minimum, start <= data.count - length else { throw LegacyMinitabFormat.invalid }
        return start + length
    }

    private static func string(in data: Data, at start: Int) throws -> (text: String, end: Int) {
        let end = try recordEnd(data, at: start, minimum: 16)
        let size = try data.legacyWord(start + 12)
        guard size <= (end - start - 16) / 2,
              let text = String(data: try data.legacySlice(start + 16, count: size * 2), encoding: .utf16LittleEndian) else {
            throw LegacyMinitabFormat.invalid
        }
        return (text, end)
    }

    private static func layout(in data: Data, at start: Int, columns: [Column]) throws
        -> (factorial: FactorialAnalysis.Layout?, surface: ResponseSurfaceAnalysis.Layout?)? {
        let doeEnd = try recordEnd(data, at: start, minimum: 40)
        // CmDOE v4 stores 28 flags before its nested records. Earlier design or
        // plot objects precede CustomDesign when their corresponding flags are set.
        guard try data.legacyWord(start + 8) == 4,
              try data.legacySlice(start + 12, count: 15).allSatisfy({ $0 == 0 }),
              try data.legacyInteger(UInt8.self, at: start + 27) == 1 else { return nil }
        let custom = start + 40
        let created = try recordEnd(data, at: custom, minimum: 232)
        let designEnd = try recordEnd(data, at: created, minimum: 5_578)
        guard designEnd <= doeEnd, try data.legacyWord(custom + 8) == 3,
              try data.legacyWord(created + 8) == 3,
              try data.legacyWord(created + 5_574) == 50 else { return nil }

        let family = try data.legacyWord(custom + 12)
        let designType = try data.legacyWord(created + 24)
        let surface = family == 1 && designType != ResponseSurfaceAnalysis.Kind.definitiveScreening.rawValue
            ? ResponseSurfaceAnalysis.Kind(rawValue: designType) : nil
        let general = designType == MinitabFactorialDesignFormat.generalType
        guard surface != nil || (family == 0 && (designType == 0 || general)) else { return nil }
        let indices = try (0..<50).map { Int(try data.legacyInteger(Int32.self, at: custom + 32 + $0 * 4)) }
            .filter { $0 > 0 }
        let factorCount = Int(try data.legacyInteger(UInt16.self, at: created + 50))
        guard (2...50).contains(factorCount), (factorCount...50).contains(indices.count),
              surface != nil || indices.count == factorCount else { return nil }
        let available = Dictionary(uniqueKeysWithValues: columns.map { ($0.id, $0) })
        let factors = indices.map { "C\($0)" }
        let categoryIDs = try surface == nil ? [] : (0..<10).compactMap { index -> String? in
            let number = try data.legacyWord(created - 40 + index * 4)
            return number > 0 ? "C\(number)" : nil
        }
        var categorical = Set(categoryIDs)
        let continuous = factors.filter { !categorical.contains($0) }
        guard categorical.count == categoryIDs.count, categorical.isSubset(of: Set(factors)),
              surface == nil || continuous.count == factorCount else { return nil }
        let references = try [16, 20, 24, 28].map { Int(try data.legacyInteger(Int32.self, at: custom + $0)) }
        let roles = references.map { $0 > 0 ? "C\($0)" : nil }
        let ids = factors + roles.compactMap { $0 }
        guard Set(ids).count == ids.count, ids.allSatisfy({ available[$0] != nil }) else { return nil }

        // Five serialized strings separate the column table and the flags.
        var flag = custom + 232
        for _ in 0..<5 {
            flag = try recordEnd(data, at: flag, minimum: 16)
            guard flag <= created else { return nil }
        }
        guard flag + 9 < created else { return nil }
        let uncoded = try data.legacyInteger(UInt8.self, at: flag + 9)
        guard uncoded <= 1 else { return nil }

        var offset = created + 5_578
        var levels: [String: [Cell]] = [:]
        for id in continuous {
            let end = try recordEnd(data, at: offset, minimum: 36)
            guard end <= designEnd, let factor = available[id],
                  let settings = try factorLevels(in: data, at: offset, end: end, kind: factor.kind, general: general,
                                                  surface: surface != nil) else { return nil }
            if settings.categorical { categorical.insert(id) }
            if !settings.categorical || surface == nil { levels[id] = settings.values }
            offset = end
        }
        if !categoryIDs.isEmpty {
            // Factors has 50 slots and ProcVars has 7. A counted CFactors vector follows in the v3 extension.
            for _ in continuous.count..<50 { offset = try recordEnd(data, at: offset) }
            guard offset <= designEnd - 4, try data.legacyWord(offset) == 7 else { return nil }
            offset += 4
            for _ in 0..<7 { offset = try recordEnd(data, at: offset) }
            guard offset <= designEnd - 49, try data.legacyWord(offset) == designEnd - offset - 4,
                  try data.legacyWord(offset + 12) == 16 else { return nil }
            offset += 28
            guard try data.legacyWord(offset) == designEnd - offset - 4,
                  try data.legacyWord(offset + 4) == categoryIDs.count else { return nil }
            offset += 8
            for id in categoryIDs {
                let end = try recordEnd(data, at: offset, minimum: 36)
                guard end <= designEnd - 13, let factor = available[id],
                      let settings = try factorLevels(in: data, at: offset, end: end, kind: factor.kind,
                                                      general: false, surface: true), settings.categorical else { return nil }
                levels[id] = settings.values
                offset = end
            }
            guard offset == designEnd - 13 else { return nil }
        }
        let columnsLayout = FactorialAnalysis.Layout(factors: factors, block: roles[0], center: roles[1],
                                            runOrder: roles[3], coded: uncoded == 0, levels: levels,
                                            isGeneralFull: general ? true : nil, standardOrder: roles[2])
        if let surface {
            let alpha = Double(bitPattern: try data.legacyInteger(UInt64.self, at: created + 1_118))
            return (nil, .init(kind: surface, alpha: alpha.isFinite && alpha > 0 ? alpha : nil,
                               columns: columnsLayout, categorical: categorical))
        }
        return (columnsLayout, nil)
    }

    private static func factorLevels(in data: Data, at start: Int, end: Int,
                                     kind: Column.Kind, general: Bool, surface: Bool) throws
        -> (values: [Cell], categorical: Bool)? {
        guard try data.legacyWord(start + 8) == 2 else { return nil }
        let type = try data.legacyWord(start + 12)
        guard (type == 0 && kind == .numeric) || (type == 1 && kind == .text) else { return nil }
        let count = try data.legacyWord(start + 16)
        let low = try string(in: data, at: start + 36)
        let high = try string(in: data, at: low.end)
        guard high.end <= end else { return nil }
        var categorical = type == 1
        if surface {
            let name = try string(in: data, at: high.end)
            let generator = try string(in: data, at: name.end)
            // The v2 extension frames the categorical flag and the full factor name.
            guard generator.end <= end - 5,
                  try data.legacyWord(generator.end) == end - generator.end - 4 else { return nil }
            let flag = try data.legacyInteger(UInt8.self, at: generator.end + 4)
            guard flag <= 1 else { return nil }
            categorical = categorical || flag == 1
        }
        let values: [Cell]
        if (general || surface && categorical) && count >= 2 {
            guard let levels = MinitabFactorialDesignFormat.levels(high.text, count: count, isText: type == 1) else { return nil }
            values = levels
        } else if type == 1 {
            values = [.text(low.text), .text(high.text)]
        } else {
            values = try [20, 28].map {
                .number(Double(bitPattern: try data.legacyInteger(UInt64.self, at: start + $0)))
            }
        }
        if surface && categorical { return (values, true) }
        return MinitabFactorialDesignFormat.valid(values, isText: type == 1) ? (values, categorical) : nil
    }

    private static func values(in data: Data, id: String, limit: Int) throws -> Column {
        let invalid = LegacyMinitabFormat.invalid
        let parsed = try string(in: data, at: 12)
        let kindOffset = try recordEnd(data, at: parsed.end)
        let kind = try data.legacyWord(kindOffset)
        let name = parsed.text.isEmpty ? id : parsed.text
        if kind == 0 { return Column(id: id, name: name, kind: .numeric, values: [], storedRowCount: 0) }
        guard (1...3).contains(kind) else { throw invalid }
        let variable = try recordEnd(data, at: kindOffset + 4)
        let end = try recordEnd(data, at: variable, minimum: 37)
        let payload = variable + 20
        let payloadEnd = try recordEnd(data, at: payload, minimum: 17)
        let count = try data.legacyWord(payload + 12)
        let columnCount = try data.legacyWord(payload + 16)
        let encoding = try data.legacyWord(variable + 16)
        guard payloadEnd <= end, count <= limit, columnCount == 1, encoding == (kind == 3 ? 2 : 1) else { throw invalid }
        var values: [Cell] = []
        if kind == 3 {
            let present = try data.legacySlice(payload + 25, count: 1).first!
            let stored = try data.legacyWord(payload + 26)
            guard present == 1, stored == count else { throw invalid }
            var offset = payload + 30
            for _ in 0..<count {
                let parsed = try string(in: data, at: offset)
                guard parsed.end <= payloadEnd else { throw invalid }
                values.append(parsed.text.isEmpty ? .missing : .text(parsed.text))
                offset = parsed.end
            }
        } else {
            let present = try data.legacySlice(payload + 24, count: 1).first!
            let stored = try data.legacyWord(payload + 25)
            let start = payload + 29
            guard present == 1, stored == count, start <= payloadEnd, count <= (payloadEnd - start) / 8 else { throw invalid }
            values = try (0..<count).map { index in
                let value = Double(bitPattern: try data.legacyInteger(UInt64.self, at: start + index * 8))
                guard value.isFinite else { throw invalid }
                return value == WorkbookReading.minitabMissingNumber ? .missing : .number(value)
            }
        }
        let columnKind: Column.Kind = kind == 3 ? .text : kind == 2 ? .dateSerial : .numeric
        let display: Column.DateDisplay? = kind == 2
            ? values.contains { $0.number.map { $0 != floor($0) } == true } ? .dateTime : .date : nil
        return Column(id: id, name: name, kind: columnKind, values: values, storedRowCount: count, dateDisplay: display)
    }
}
