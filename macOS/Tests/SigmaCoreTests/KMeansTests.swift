import XCTest
@testable import SigmaCore

final class KMeansTests: XCTestCase {
    func testPublishedBusinessMetricsAffiliationsAndCentroids() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_KMEANS_SAMPLES"] else {
            throw XCTSkip("MINITAB_KMEANS_SAMPLES is not set")
        }
        let input = URL(fileURLWithPath: root).appendingPathComponent("BusinessMetrics.MWX")
        let sheet = try XCTUnwrap(WorkbookReading.read(input).sheets.first)
        let result = try KMeans.fit(Array(sheet.columns[1...4]), initial: .column(sheet.columns[5]), standardized: true)
        let groups = result.partition.clusters
        XCTAssertEqual(result.partition.membership.map(Double.init), sheet.columns[6].sampleNumbers.compactMap { $0 })
        XCTAssertEqual(groups.map { $0.members.count }, [4, 8, 10])
        XCTAssertEqual(result.initialColumn, "Initial")
        XCTAssertEqual(result.partition.grandCentroid, [0, 0, 0, 0])
        XCTAssertEqual(result.passes, 2)
        for (index, values) in [[1.2318, 1.2942, 1.1866, 1.2030], [0.5225, 0.2217, 0.5157, 0.5479],
                                [-0.9108, -0.6950, -0.8872, -0.9195]].enumerated() {
            for (value, expected) in zip(try XCTUnwrap(groups[index].centroid), values) {
                XCTAssertEqual(value, expected, accuracy: 0.00005)
            }
        }
        for (index, group) in groups.enumerated() {
            XCTAssertEqual(try XCTUnwrap(group.sumOfSquares), [1.593, 8.736, 12.921][index], accuracy: 0.0005)
            XCTAssertEqual(try XCTUnwrap(group.averageDistance), [0.578, 0.964, 1.093][index], accuracy: 0.0005)
            XCTAssertEqual(try XCTUnwrap(group.maximumDistance), [0.884, 1.656, 1.463][index], accuracy: 0.0005)
        }
        XCTAssertEqual(try XCTUnwrap(result.partition.centroidDistance(groups[0], groups[1])), 1.5915, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(result.partition.centroidDistance(groups[0], groups[2])), 4.1658, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(result.partition.centroidDistance(groups[1], groups[2])), 2.6488, accuracy: 0.00005)
    }

    func testNumberUsesSequentialUpdatesAndKeepsAssignmentsOnTies() throws {
        let sheet = try XCTUnwrap(workbook("X,Y\n0,10\n2,10\n3,10\n5,10\n6,10\n").sheets.first)
        let result = try KMeans.fit(sheet.columns, initial: .count(2))
        XCTAssertEqual(result.partition.membership, [1, 2, 2, 2, 2])
        XCTAssertEqual(result.partition.clusters[1].centroid, [4, 10])
        XCTAssertEqual(result.passes, 2)
        let singleton = try KMeans.fit(sheet.columns, initial: .count(5))
        XCTAssertEqual(singleton.partition.membership, [1, 2, 3, 4, 5])
        let duplicate = try XCTUnwrap(workbook("X,Y\n0,0\n0,0\n1,1\n").sheets.first)
        let tied = try KMeans.fit(duplicate.columns, initial: .count(2))
        XCTAssertEqual(tied.partition.membership, [2, 2, 1])
        XCTAssertEqual(tied.passes, 3)
    }

    func testRawMembershipAndDistancesAreInvariantToLargeOffsets() throws {
        func shifted(_ x: [Double], _ y: [Double]) -> [Column] {
            [x, y].enumerated().map { index, values in
                Column(id: "C\(index + 1)", name: "X\(index)", kind: .numeric,
                       values: values.map { Cell.number($0 + (index == 0 ? 1e16 : -1e16)) })
            }
        }
        let mixed = shifted([6,20,16,16,20,6,18,12,10], [22,24,4,14,2,20,16,16,20])
        let fit = try KMeans.fit(mixed, initial: .count(2))
        XCTAssertEqual(fit.partition.membership, [1,2,2,2,2,1,2,2,1])

        let columns = shifted([0,12,2,2,2,14], [0,0,0,0,0,0])
        let kmeans = try KMeans.fit(columns, initial: .count(2))
        let tree = try HierarchicalClustering.fit(columns, mode: .observations, partition: .count(2))
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 6, columns: columns)
        let project = SigmaProject(workbook: Workbook(name: "Book", sheets: [sheet]), runs: [kmeans.report(in: sheet)])
        let reopened = try SigmaProject.decode(project.encode())
        for partition in [kmeans.partition, tree.finalPartition, try XCTUnwrap(reopened.runs.first?.kMeans?.partition)] {
            let groups = partition.clusters
            XCTAssertEqual(partition.membership, [1,2,1,1,1,2])
            XCTAssertEqual(groups.map(\.sumOfSquares), [3, 2])
            XCTAssertEqual(groups.map(\.averageDistance), [0.75, 1])
            XCTAssertEqual(groups.map(\.maximumDistance), [1.5, 1])
            XCTAssertEqual(partition.centroidDistance(groups[0], groups[1]), 11.5)
            XCTAssertEqual(partition.centroidDistanceColumns()[0].numbers, [1.5,10.5,0.5,0.5,0.5,12.5])
        }
    }

    func testStoredClusterRejectsInvalidLowPartsAndHandlesDifferentWidths() throws {
        let inputs = try XCTUnwrap(workbook("X,Y,Z\n1,2,3\n2,3,4\n4,5,6\n").sheets.first).columns
        let fit = try KMeans.fit(inputs, initial: .count(1)).partition
        let shorter = try KMeans.fit(Array(inputs.prefix(2)), initial: .count(1)).partition
        XCTAssertNil(fit.centroidDistance(shorter.clusters[0], fit.clusters[0]))
        XCTAssertNil(fit.centroidDistance(fit.clusters[0], shorter.clusters[0]))
        for invalid in [[0.0], [1, 0, 0]] {
            var groups = fit.clusters
            groups[0].centroidResidual = invalid
            let bad = ClusterPartition(variables: fit.variables, labels: fit.labels, clusters: groups,
                                       membership: fit.membership, grandCentroid: fit.grandCentroid, coordinates: fit.coordinates)
            XCTAssertThrowsError(try bad.validate())
        }
    }

    func testStandardizedCentersKeepFractionalMeanAtLargeOffsets() throws {
        let columns = [1e16, -1e16].enumerated().map { index, offset in
            Column(id: "C\(index + 1)", name: "X\(index)", kind: .numeric,
                   values: [0.0, 2, 2, 2].map { Cell.number(offset + $0) })
        }
        let fit = try KMeans.fit(columns, initial: .count(2), standardized: true)
        XCTAssertEqual(fit.partition.membership, [1, 2, 2, 2])
        for (cluster, expected) in zip(fit.partition.clusters, [-1.5, 0.5]) {
            for value in try XCTUnwrap(cluster.centroid) {
                XCTAssertEqual(value, expected, accuracy: 1e-14)
            }
        }
    }

    func testInitialColumnValidationAndCancellation() throws {
        let sheet = try XCTUnwrap(workbook("X,Y,Z\n0,0,1\n10,10,3\n5,5,0\n").sheets.first)
        let data = Array(sheet.columns.prefix(2))
        XCTAssertThrowsError(try KMeans.fit(data, initial: .column(sheet.columns[2])))
        XCTAssertThrowsError(try KMeans.fit(data, initial: .count(4)))
        XCTAssertThrowsError(try KMeans.fit(data, initial: .count(2), cancellation: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
        let incomplete = try XCTUnwrap(workbook("X,Y\n0,0\n5,\n10,10\n").sheets.first)
        XCTAssertThrowsError(try KMeans.fit(incomplete.columns, initial: .count(2)))
        let empty = Column(id: "C7", name: "Пустые коды", kind: .numeric, values: [.number(0), .number(0), .number(0)])
        XCTAssertThrowsError(try KMeans.fit(data, initial: .column(empty)))
    }

    func testMPXRetainsKMeansMembershipCentersAndBriefLevel() throws {
        let book = try workbook("X,Y,Start\n0,0,1\n10,10,2\n1,1,1\n11,11,2\n")
        let sheet = book.sheets[0]
        let columns = Array(sheet.columns.prefix(2))
        let full = try KMeans.fit(columns, initial: .column(sheet.columns[2]))
        let brief = try KMeans.fit(columns, initial: .count(2), standardized: true, detail: 1)
        let reports = [full, brief].map { $0.report(in: sheet) }
        var project = SigmaProject(workbook: book, runs: reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 2)
            for (saved, original) in zip(project.runs, reports) {
                let fit = try XCTUnwrap(saved.kMeans)
                XCTAssertEqual(fit, original.kMeans)
                XCTAssertEqual(saved.inputs, original.inputs)
                XCTAssertEqual(project.isOutdated(saved), stale)
                XCTAssertNil(saved.minitabTables)
                let parts = try ResultOutputExport.prepare(saved, source: stale ? .changed : .current)
                let tables = parts.compactMap { part -> MinitabProjectTable? in
                    if case .table(let table) = part { return table }
                    return nil
                }
                XCTAssertEqual(tables.count, fit.detail == 2 ? 5 : 3)
                XCTAssertEqual(tables[2].rows.map { $0[1] }, fit.partition.membershipColumn().values)
                if fit.detail == 2 {
                    XCTAssertEqual(tables[3].rows[0].dropFirst(), [.number(0.5), .number(0.5)])
                    XCTAssertEqual(try XCTUnwrap(tables[4].rows[0][2].number), sqrt(200), accuracy: 1e-12)
                }
                var unrelated = saved
                unrelated.minitabOutputText = ["Extra"]
                XCTAssertThrowsError(try ResultOutputExport.plainText(unrelated))
            }
        }
    }

    func testSessionStorageBriefAndProjectRoundTrip() throws {
        let original = try workbook("X,Y,Start\n0,0,1\n10,10,2\n1,1,0\n11,11,0\n")
        let sheet = try XCTUnwrap(original.sheets.first)
        let run = try SessionCommands.execute("""
            KMEANS C1-C2;
              INITIAL C3;
              MEMBERSHIP C4;
              DISTANCE C5-C6.
            """, workbook: original, sheetID: sheet.id)
        XCTAssertNil(run.issue)
        let report = try XCTUnwrap(run.reports.first)
        let result = try XCTUnwrap(report.kMeans)
        XCTAssertEqual(result.partition.membership, [1, 2, 1, 2])
        XCTAssertEqual(run.worksheet.columns[3].values, result.partition.membershipColumn().values)
        XCTAssertEqual(run.worksheet.columns.suffix(2).map(\.values), result.partition.centroidDistanceColumns().map(\.values))
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        XCTAssertFalse(project.isOutdated(report))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let ambiguous = try SessionCommands.execute("KMEA C1-C2;\n NUMB 2;\n INIT C3.", workbook: original, sheetID: sheet.id)
        XCTAssertNotNil(ambiguous.issue)
        XCTAssertEqual(ambiguous.workbook, original)
        let silent = try SessionCommands.execute("KMEANS C1-C2;\n NUMBER 2;\n MEMBERSHIP C4;\n BRIEF 0.",
                                                  workbook: original, sheetID: sheet.id)
        XCTAssertNil(silent.issue)
        XCTAssertTrue(silent.reports.isEmpty)
        XCTAssertEqual(silent.worksheet.columns.count, 4)
        let conflict = try SessionCommands.execute("KMEANS C1-C2;\n NUMBER 2;\n MEMBERSHIP C4;\n DISTANCE C4-C5.",
                                                    workbook: original, sheetID: sheet.id)
        XCTAssertNotNil(conflict.issue)
        XCTAssertEqual(conflict.workbook, original)
    }

    private func workbook(_ csv: String) throws -> Workbook {
        try DelimitedWorkbook.read(Data(csv.utf8), name: "Кластеры")
    }
}
