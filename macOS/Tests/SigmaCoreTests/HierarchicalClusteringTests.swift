import XCTest
@testable import SigmaCore

final class HierarchicalClusteringTests: XCTestCase {
    func testPublishedGloveTestersDistancesAndFourClusters() throws {
        let workbook = try sample("GloveTesters.MWX")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let fit = try HierarchicalClustering.fit(sheet.columns, mode: .observations, linkage: .complete,
                                                 standardized: true, partition: .count(4))
        let expected = [0.16275, 0.21715, 0.22669, 0.33905, 0.45339, 0.46378, 0.56285, 0.56285, 0.67146,
                        0.81080, 0.81080, 0.89027, 0.96617, 1.01716, 1.61760, 1.81904, 2.82229, 2.86421, 4.78739]
        XCTAssertEqual(fit.merges.count, expected.count)
        for (step, distance) in zip(fit.merges, expected) {
            XCTAssertEqual(step.distance, distance, accuracy: 0.000005)
        }
        XCTAssertEqual(fit.merges[15].similarity, 62.0036, accuracy: 0.00005)
        XCTAssertEqual(fit.merges[16].similarity, 41.0474, accuracy: 0.00005)
        XCTAssertEqual(fit.clusters.map { $0.members.map { $0 + 1 } },
                       [[1, 3, 6, 9, 10, 11, 15], [2, 5, 8, 14, 17, 18, 20], [4, 12, 19], [7, 13, 16]])
        XCTAssertEqual(try XCTUnwrap(fit.clusters[0].sumOfSquares), 3.2571263081, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(fit.clusters[1].averageDistance), 0.5813895887, accuracy: 1e-9)
        let cut = try HierarchicalClustering.fit(sheet.columns, mode: .observations, linkage: .complete,
                                                 standardized: true, partition: .similarity(60))
        XCTAssertEqual(cut.membership, fit.membership)

        let single = try HierarchicalClustering.fit(sheet.columns, mode: .observations, linkage: .complete, standardized: true)
        let group = try XCTUnwrap(single.clusters.first)
        XCTAssertEqual(try XCTUnwrap(group.sumOfSquares), 76, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(group.averageDistance), 1.91323, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(group.maximumDistance), 2.53613, accuracy: 0.00001)
    }

    func testPublishedCollegeAdmissionsAndFixedSimilarityScale() throws {
        let workbook = try sample("CollegeAdmissions.MWX")
        let spreadsheet = try XCTUnwrap(workbook.sheets.first)
        let fit = try HierarchicalClustering.fit(spreadsheet.columns, mode: .variables, linkage: .average, partition: .count(3))
        let distances = [0.120669, 0.136904, 0.253700, 0.403775]
        let similarities = [93.9666, 93.1548, 87.3150, 79.8113]
        XCTAssertEqual(fit.maximumDistance, 2)
        for index in distances.indices {
            XCTAssertEqual(fit.merges[index].distance, distances[index], accuracy: 0.0000005)
            XCTAssertEqual(fit.merges[index].similarity, similarities[index], accuracy: 0.00005)
        }
        XCTAssertEqual(fit.clusters.map { $0.members.map { fit.labels[$0] } },
                       [["Newspaper"], ["Radios", "TV Sets"], ["Literacy Rate", "University"]])
        let sameMatrix = try HierarchicalClustering.fitMatrix(fit.distanceColumns(), mode: .variables, linkage: .average)
        XCTAssertEqual(sameMatrix.merges.map(\.distance), fit.merges.map(\.distance))
        XCTAssertLessThan(sameMatrix.maximumDistance, fit.maximumDistance)
        let absolute = try HierarchicalClustering.fit(spreadsheet.columns, mode: .variables, metric: .absoluteCorrelation)
        XCTAssertEqual(absolute.maximumDistance, 1)
    }

    func testLinkagesUseThePublishedDistanceRecurrencesAndPreserveInversions() throws {
        let input = try csv("A,B,C,D\n0,2,3,10\n2,0,5,8\n3,5,0,6\n10,8,6,0\n")
        let cols = try XCTUnwrap(input.sheets.first).columns
        let expected: [(HierarchicalClustering.Linkage, Double)] = [
            (.single, 6), (.average, 8), (.complete, 10), (.mcquitty, 7.5), (.centroid, 62.0 / 9), (.median, 6.375), (.ward, 31.0 / 3)
        ]
        for (linkage, distance) in expected {
            let fit = try HierarchicalClustering.fitMatrix(cols, mode: .observations, linkage: linkage)
            XCTAssertEqual(fit.merges.first?.distance, 2)
            XCTAssertEqual(try XCTUnwrap(fit.merges.last?.distance), distance, accuracy: 1e-12, linkage.rawValue)
            XCTAssertNil(fit.grandCentroid)
        }
        let inverse = try XCTUnwrap(csv("A,B,C\n0,2,2.1\n2,0,2.1\n2.1,2.1,0\n").sheets.first).columns
        let fit = try HierarchicalClustering.fitMatrix(inverse, mode: .observations, linkage: .median, partition: .count(2))
        XCTAssertEqual(fit.merges.map(\.distance), [2, 1.6])
        XCTAssertNil(fit.cutDistance)
    }

    func testDistanceMetricsAndInvalidData() throws {
        let sheet = try XCTUnwrap(csv("A,B\n1,2\n4,6\n6,3\n").sheets.first)
        let metrics: [(HierarchicalClustering.Distance, Double)] = [
            (.euclidean, 5), (.squaredEuclidean, 25), (.manhattan, 7),
            (.pearson, sqrt(9.0 / (19.0 / 3) + 16.0 / (13.0 / 3))),
            (.squaredPearson, 9.0 / (19.0 / 3) + 16.0 / (13.0 / 3))
        ]
        for (metric, value) in metrics {
            let result = try HierarchicalClustering.fit(sheet.columns, mode: .observations, metric: metric)
            XCTAssertEqual(try XCTUnwrap(result.distanceColumns()[0].values[1].number), value, accuracy: 1e-12)
        }
        let absent = try XCTUnwrap(csv("A,B\n1,2\n,6\n6,3\n").sheets.first)
        XCTAssertThrowsError(try HierarchicalClustering.fit(absent.columns, mode: .observations))
        let asymmetric = try XCTUnwrap(csv("A,B\n0,1\n2,0\n").sheets.first)
        XCTAssertThrowsError(try HierarchicalClustering.fitMatrix(asymmetric.columns, mode: .variables))
        let flat = try XCTUnwrap(csv("A,B\n1,1\n1,1\n").sheets.first)
        let tied = try HierarchicalClustering.fit(flat.columns, mode: .observations)
        XCTAssertEqual(tied.merges.first?.similarity, 100)
        XCTAssertThrowsError(try HierarchicalClustering.fit(flat.columns, mode: .observations, standardized: true))
    }

    func testSessionMatricesStorageAndProjectRoundTrip() throws {
        let workbook = try csv("A,B,Label\n1,2,First\n2,2,Second\n10,12,Third\n11,12,Fourth\n")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let execution = try SessionCommands.execute("""
            CLUOBS C1-C2;
              COMPLETE;
              NUMBER 2;
              DENDOGRAM;
              TITLE "Cluster sample";
              CASE C3;
              YDISTANCE;
              PERPAGE 2;
              MEMBERSHIP C4;
              DISTANCE C5-C6;
              DMATRIX M1.
            CLUOBS M1;
              COMPLETE;
              NUMBER 2;
              BRIEF 1.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        XCTAssertEqual(execution.reports.count, 2)
        let fit = try XCTUnwrap(execution.reports.first?.clustering)
        let recycled = try XCTUnwrap(execution.reports.last?.clustering)
        XCTAssertEqual(fit.labels, ["First", "Second", "Third", "Fourth"])
        XCTAssertEqual(fit.display.axis, .distance)
        XCTAssertEqual(fit.display.perPage, 2)
        XCTAssertEqual(fit.display.title, "Cluster sample")
        XCTAssertEqual(fit.membership, [1, 1, 2, 2])
        XCTAssertEqual(fit.membership, recycled.membership)
        XCTAssertEqual(execution.worksheet.columns[3].values, fit.membershipColumn().values)
        XCTAssertEqual(execution.worksheet.columns[4].values, fit.centroidDistanceColumns()[0].values)
        XCTAssertEqual(execution.worksheet.storedMatrixIDs, [1])
        XCTAssertFalse(recycled.display.dendrogram)
        let project = SigmaProject(workbook: execution.workbook, runs: execution.reports)
        let reopened = try SigmaProject.decode(project.encode())
        XCTAssertEqual(reopened, project)
        let invalid = try SessionCommands.execute("CLUOBS M1;\n NUMBER 2;\n MANHATTAN.", workbook: reopened.workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, reopened.workbook)
        let hidden = try SessionCommands.execute("CLUV C1-C2;\n ABSC;\n DMATRIX M2;\n BRIEF 0.",
                                                  workbook: reopened.workbook, sheetID: sheet.id)
        XCTAssertNil(hidden.issue)
        XCTAssertEqual(hidden.worksheet.storedMatrixIDs, [1, 2])
        XCTAssertTrue(hidden.reports.isEmpty)
    }

    private func csv(_ text: String) throws -> Workbook {
        try DelimitedWorkbook.read(Data(text.utf8), name: "Кластеры")
    }

    private func sample(_ name: String) throws -> Workbook {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_CLUSTER_SAMPLES"] else {
            throw XCTSkip("MINITAB_CLUSTER_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: root).appendingPathComponent(name))
    }
}
