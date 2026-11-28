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
