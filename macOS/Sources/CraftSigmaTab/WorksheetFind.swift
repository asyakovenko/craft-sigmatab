import Foundation
import SigmaCore
import SwiftUI

enum WorksheetFind {
    struct Position: Equatable, Hashable, Sendable {
        let row: Int
        let columnID: String
    }

    struct Match: Equatable, Sendable {
        let sheetID: Int
        let sheetRevision: UUID?
        let position: Position
        let wrapped: Bool

        func isCurrent(in sheet: Worksheet, visibleRows: IndexSet? = nil) -> Bool {
            guard sheet.id == sheetID, sheet.dataRevision == sheetRevision,
                  (0..<max(0, sheet.rowCount)).contains(position.row),
                  let column = sheet.visibleColumns.first(where: { $0.id == position.columnID }),
                  position.row < column.values.count else { return false }
            if let visibleRows, !visibleRows.contains(position.row) { return false }
            return true
        }
    }

    struct Context: Equatable, Sendable {
        let sheetID: Int
        let dataRevision: UUID?
        let rowCount: Int
        let columnIDs: [String]
        let visibleRows: IndexSet?

        init(sheet: Worksheet, visibleRows: IndexSet? = nil) {
            sheetID = sheet.id
            dataRevision = sheet.dataRevision
            rowCount = sheet.rowCount
            columnIDs = sheet.visibleColumns.map(\.id)
            let limit = 0..<max(0, sheet.rowCount)
            self.visibleRows = visibleRows.map { $0.intersection(IndexSet(integersIn: limit)) }
        }

        func matches(_ sheet: Worksheet, visibleRows: IndexSet? = nil) -> Bool {
            self == Context(sheet: sheet, visibleRows: visibleRows)
        }
    }

    enum Outcome: Equatable, Sendable {
        case emptyQuery
        case noVisibleCells
        case noMatch
        case found(Match)
    }

    static func findNext(in sheet: Worksheet, query: String, from current: Position? = nil,
                         visibleRows: IndexSet? = nil) -> Outcome {
        guard !query.isEmpty else { return .emptyQuery }
        let columns = sheet.visibleColumns
        let rowLimit = 0..<max(0, sheet.rowCount)
        guard !columns.isEmpty, !rowLimit.isEmpty else { return .noVisibleCells }

        let clippedRows = visibleRows?.intersection(IndexSet(integersIn: rowLimit))
        let rowRanges = (clippedRows ?? IndexSet(integersIn: rowLimit)).rangeView
        guard !rowRanges.isEmpty else { return .noVisibleCells }
        // dataRowCount scans trailing missing values. Compute it once per column.
        let ends = columns.map { $0.kind == .text ? 0 : $0.dataRowCount }

        func outcome(row: Int, columnIndex: Int, wrapped: Bool) -> Outcome? {
            let column = columns[columnIndex]
            guard row >= 0, row < column.values.count else { return nil }
            let cell = column.values[row]
            let text: String
            if cell == .missing {
                text = row < ends[columnIndex] ? "*" : ""
            } else {
                text = column.displayText(for: cell)
            }
            guard !text.isEmpty,
                  text.range(of: query, options: .caseInsensitive) != nil else { return nil }
            return .found(Match(sheetID: sheet.id, sheetRevision: sheet.dataRevision,
                                position: Position(row: row, columnID: column.id), wrapped: wrapped))
        }

        let start = current.flatMap { position -> (row: Int, column: Int)? in
            guard rowLimit.contains(position.row), clippedRows?.contains(position.row) != false,
                  let index = columns.firstIndex(where: { $0.id == position.columnID }),
                  position.row < columns[index].values.count else { return nil }
            return (position.row, index)
        }

        // Continue after the active cell, then wrap and check that cell last.
        for wrapped in [false, true] {
            if wrapped && start == nil { break }
            for range in rowRanges {
                let first = wrapped ? range.lowerBound : max(range.lowerBound, start?.row ?? 0)
                let limit = wrapped ? min(range.upperBound, (start?.row ?? 0) + 1) : range.upperBound
                guard first < limit else { continue }
                for row in first..<limit {
                    if Task.isCancelled { return .noMatch }
                    var indices = columns.indices
                    if let start, row == start.row {
                        indices = wrapped ? 0..<(start.column + 1) : (start.column + 1)..<columns.count
                    }
                    for index in indices {
                        if let match = outcome(row: row, columnIndex: index, wrapped: wrapped) { return match }
                    }
                }
            }
        }
        return .noMatch
    }

    static func search(_ sheet: Worksheet, query: String, from current: Position?) async -> Outcome {
        findNext(in: sheet, query: query, from: current)
    }
}

struct WorksheetFindBar: View {
    let workspace: Workspace
    let sheet: Worksheet
    @Binding var query: String
    @Binding var request: WorkspaceWorksheetToolbarRequest?
    let reveal: (WorksheetFind.Position) -> Void
    @FocusState private var focused: Bool
    @State private var status = ""
    @State private var searchID: UUID?

    var body: some View {
        HStack {
            TextField("Найти на листе", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(start)
                .accessibilityHint("Поиск по видимым ячейкам без учёта регистра")
            Button("Найти далее", action: start).disabled(query.isEmpty)
            if searchID != nil { ProgressView().controlSize(.small) }
            if !status.isEmpty { Text(status).font(.callout).foregroundStyle(.secondary) }
            Button("Закрыть") { request = nil }.keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .onChange(of: request, initial: true) { _, value in
            focused = true
            if value?.command == .findNext && !query.isEmpty { start() }
        }
        .onChange(of: query) { status = ""; searchID = nil }
        .onChange(of: WorksheetFind.Context(sheet: sheet)) { status = ""; searchID = nil }
        .task(id: searchID) {
            guard let token = searchID else { return }
            let outcome = await WorksheetFind.search(sheet, query: query, from: workspace.worksheetLinkTable?.findPosition)
            guard !Task.isCancelled, token == searchID else { return }
            searchID = nil
            switch outcome {
            case .emptyQuery: return
            case .noVisibleCells: status = "Нет видимых ячеек"
            case .noMatch: status = "Совпадений нет"
            case .found(let match):
                guard let current = workspace.activeSheet, match.isCurrent(in: current),
                      workspace.projectID == request?.projectID else { return }
                reveal(match.position)
                let address = "\(match.position.columnID)[\(match.position.row + 1)]"
                status = match.wrapped ? "С начала листа · \(address)" : address
            }
            AccessibilityNotification.Announcement(status).post()
        }
    }

    private func start() {
        guard !query.isEmpty else { return }
        focused = true
        status = ""
        searchID = UUID()
    }
}
