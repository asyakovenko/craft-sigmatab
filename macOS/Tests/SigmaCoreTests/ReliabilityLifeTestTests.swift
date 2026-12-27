import Foundation
import XCTest
@testable import SigmaCore

final class ReliabilityLifeTestTests: XCTestCase {
    func testMPXRetainsReliabilityFitsAndForecasts() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let base = URL(fileURLWithPath: root).appendingPathComponent("20261125-analysis-components")
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        for sample in [
            "accelerated-life-testing/CurrentLeakageAlt",
            "cox-regression/BoneMarrowCox",
            "cox-regression/LarynxCox",
            "probit-analysis/LightBulbProbit",
            "probit-analysis/WindshieldProbit",
            "regression-with-life-data/JetEngineLifeRegression",
            "repairable-systems/AirConditionerGrowth",
            "repairable-systems/BrakeRepairGrowth",
            "warranty-prediction/CompressorWarrantyForecast"
        ] {
            var project = try WorkbookReading.openProject(base.appendingPathComponent(sample + ".sigmatab"))
            let original = try XCTUnwrap(project.runs.first)
            XCTAssertEqual(project.runs.count, 1)
            for stale in [false, false, true] {
                if stale { project.workbook.sheets[0].dataRevision = UUID() }
                let file = try MinitabProjectWriting.fileContents(project)
                try file.data.write(to: path)
                project = try WorkbookReading.openProject(path)
                XCTAssertEqual(project.runs.count, 1, sample)
                guard let run = project.runs.first else { break }
                XCTAssertNil(file.compatibilityWarning, sample)
                XCTAssertEqual(run.inputs, original.inputs)
                XCTAssertEqual(run.title, original.title)
                XCTAssertEqual(run.warrantyPrediction, original.warrantyPrediction)
                XCTAssertEqual(run.parametricGrowth, original.parametricGrowth)
                XCTAssertEqual(run.repairableGrowth, original.repairableGrowth)
                XCTAssertEqual(run.lifeRegression, original.lifeRegression)
                XCTAssertEqual(run.coxRegression, original.coxRegression)
                XCTAssertEqual(run.probit, original.probit)
                XCTAssertNil(run.minitabTables)
                XCTAssertEqual(project.isOutdated(run), stale)
                let text = try ResultOutputExport.plainText(run)
                if run.warrantyPrediction != nil {
                    XCTAssertTrue(text.contains("Прогноз отказов") && text.contains("Прогноз затрат"))
                    let row = try XCTUnwrap(run.warrantyPrediction?.forecast.first)
                    XCTAssertEqual(row.failures.value, 13.107304049526586, accuracy: 1e-10)
                    XCTAssertEqual(try XCTUnwrap(row.cost?.value), 250 * row.failures.value, accuracy: 1e-9)
                } else if run.parametricGrowth != nil {
                    XCTAssertTrue(text.contains("Форма") && text.contains("Масштаб"))
                } else if run.repairableGrowth != nil {
                    XCTAssertTrue(text.contains("Разность накопленных средних"))
                } else {
                    XCTAssertTrue(text.contains("Коэффициенты"))
                    if run.coxRegression != nil { XCTAssertTrue(text.contains("Относительные риски")) }
                    else { XCTAssertTrue(text.contains("Процентили")) }
                }
            }
        }
    }

    func testPublishedWindingsLifeTestSession() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_RELIABILITY_ID_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/right-censored-distribution-id"
        let url = URL(fileURLWithPath: folder).appendingPathComponent("EngineWindingReliability.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide EngineWindingReliability.MWX.") }
        let book = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(book.sheets.first)
        let outcome = try SessionCommands.execute("""
            LTEST C1 C3;
              CENSOR C2 C4;
              CVALUE 0;
              LNORMAL;
              PTILES .1;
              TIMES 30 70.
            LTEST C1 C3;
              CENSOR C2 C4;
              KMESTIMATE;
              TCHISQTESTS.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 2)
        let parametric = try XCTUnwrap(outcome.reports.first?.reliabilityLifeTest)
        let nonparametric = try XCTUnwrap(outcome.reports.last?.reliabilityLifeTest)
        XCTAssertEqual(parametric.overview.samples.map(\.failures), [37, 34])
        XCTAssertEqual(parametric.overview.samples.map(\.censored), [13, 6])
        for (index, expected) in [13.3317, 3.93505].enumerated() {
            let fit = try XCTUnwrap(parametric.overview.samples[index].fit?.candidates.first)
            XCTAssertEqual(try XCTUnwrap(fit.percentiles[0]?.value), expected, accuracy: 0.0001)
        }
        let at70 = try XCTUnwrap(parametric.probabilities[0][1].survival)
        XCTAssertEqual(at70.value, 0.374299, accuracy: 2e-6)
        XCTAssertEqual(try XCTUnwrap(at70.lower), 0.263102, accuracy: 2e-6)
        XCTAssertEqual(try XCTUnwrap(at70.upper), 0.497141, accuracy: 2e-6)
        let location = try XCTUnwrap(parametric.overview.samples[0].fit?.candidates.first?.inference?.parameters.first)
        XCTAssertEqual(location.value, 4.09267, accuracy: 5e-6)
        XCTAssertEqual(try XCTUnwrap(location.standardError), 0.0719681, accuracy: 2e-6)
        let logRank = try XCTUnwrap(nonparametric.logRank), wilcoxon = try XCTUnwrap(nonparametric.wilcoxon)
        XCTAssertEqual(logRank.degreesOfFreedom, 1)
        XCTAssertEqual(wilcoxon.degreesOfFreedom, 1)
        XCTAssertEqual(logRank.statistic, 7.715210008479345, accuracy: 1e-10)
        XCTAssertEqual(logRank.p, 0.005475748950666359, accuracy: 1e-10)
        XCTAssertEqual(logRank.observed, [37, 34])
        XCTAssertEqual(wilcoxon.statistic, 13.132640324940356, accuracy: 1e-10)
        XCTAssertEqual(wilcoxon.p, 0.00029019552826766164, accuracy: 1e-10)
        let mean = try XCTUnwrap(nonparametric.characteristics[0].mean)
        XCTAssertEqual(mean.value, 63.7123, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(mean.standardError), 3.83453, accuracy: 0.00005)
        XCTAssertEqual(nonparametric.characteristics[0].median, 55)
        XCTAssertNil(nonparametric.characteristics[0].thirdQuartile)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testGroupedWeightedStorageAndFailedWriteAreAtomic() throws {
        let sheet = Worksheet(id: 1, name: "Ресурс", rowCount: 6, columns: [
            Column(id: "C1", name: "Время", kind: .numeric, values: [1, 2, 2, 3, 4, 7].map(Cell.number)),
            Column(id: "C2", name: "Отказ", kind: .numeric, values: [1, 1, 0, 1, 1, 0].map(Cell.number)),
            Column(id: "C3", name: "Частота", kind: .numeric, values: [2, 1, 1, 1, 2, 1].map(Cell.number)),
            Column(id: "C4", name: "Группа", kind: .text, values: ["A", "B", "A", "B", "A", "B"].map(Cell.text)),
            Column(id: "C5", name: "Моменты", kind: .numeric, values: [.number(1.5), .number(3), .missing, .missing, .missing, .missing], storedRowCount: 2),
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let script = """
            LTEST C1;
              BY C4;
              CENSOR C2;
              FREQUENCY C3;
              NOPARAMETRIC;
              TIMES C5;
              ECFPROBABILITY;
              NODEFAULTS;
              TPROBABILITY;
              TCHISQTESTS;
              STIME C6;
              CFPROBABILITY C7 C8;
            """
        let outcome = try SessionCommands.execute(script + "\n  CLSURVPROBABILITY C9-C12.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let result = try XCTUnwrap(outcome.reports.first?.reliabilityLifeTest)
        XCTAssertEqual(result.tables, [.probability, .comparison])
        XCTAssertTrue(result.plots.isEmpty)
        XCTAssertTrue(result.failureProbability)
        XCTAssertEqual(result.times, [1.5, 3])
        let output = try XCTUnwrap(outcome.workbook.sheets.first)
        XCTAssertEqual(output.columns.dropFirst(5).map(\.id), ["C6", "C7", "C8", "C9", "C10", "C11", "C12"])
        XCTAssertEqual(output.columns[5].sampleNumbers.compactMap { $0 }, [1.5, 3])
        XCTAssertEqual(try XCTUnwrap(output.columns[6].sampleNumbers.first ?? nil), 0.4, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(output.columns[7].sampleNumbers.last ?? nil), 2.0 / 3, accuracy: 1e-12)

        let invalid = try SessionCommands.execute(script + "\n  CLSURVPROBABILITY C9.", workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
        XCTAssertTrue(invalid.reports.isEmpty)
    }
}
