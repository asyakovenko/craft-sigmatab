import Foundation

struct MinitabTTestGraphAnnotations {
    private let sample: TTestPlots.Sample
    private let confidence: Double
    private let reference: Double?

    init?(_ plots: TTestPlots) {
        guard plots.samples.count == 1, let sample = plots.samples.first, sample.lower != nil || sample.upper != nil else { return nil }
        self.sample = sample
        confidence = plots.confidence
        reference = plots.reference
    }

    func extent(in range: ClosedRange<Double>) -> ClosedRange<Double> {
        let lower = min(range.lowerBound, sample.mean, sample.lower ?? sample.mean, reference ?? sample.mean)
        let upper = max(range.upperBound, sample.mean, sample.upper ?? sample.mean, reference ?? sample.mean)
        return lower...upper
    }

    func representations(startingAt id: Int, x: ClosedRange<Double>, y: ClosedRange<Double>) -> [[String: Any]] {
        let missing = WorkbookReading.minitabMissingNumber
        // CmIntervalBarDataRep uses Alt to select the finite endpoint of a one-sided interval.
        let alternative = sample.lower == nil ? -1 : (sample.upper == nil ? 1 : 0)
        let interval = representation(type: 29, id: id, tag: "Confidence Interval",
            stateClass: 145, stateVersion: [2, 1, 2], version: [3, 1, 3, 1, 1], x: x, y: y, fields: [
                "Alt": alternative, "SampleSize": sample.values.count, "Lower": sample.lower ?? missing,
                "Middle": sample.mean, "Upper": sample.upper ?? missing, "ConfidenceLevel": confidence,
                "DrawAtTopOfGraph": false, "AlwaysSerialize": true
            ])
        guard let reference else { return [interval] }
        return [interval, representation(type: 31, id: id + 1, tag: "Null Hypothesis",
            stateClass: 158, stateVersion: [2], version: [1, 3, 1, 1], x: x, y: y,
            fields: ["NullValue": reference])]
    }

    private func representation(type: Int, id: Int, tag: String, stateClass: Int, stateVersion: [Int],
                                version: [Int], x: ClosedRange<Double>, y: ClosedRange<Double>,
                                fields: [String: Any]) -> [String: Any] {
        let value = MinitabGraphWriting.element(0).merging([
            "DataRepType": type, "DataRepID": id, "Show": true, "Active": true, "Tag": tag,
            "ModelAttrIndex": 0, "OverlayMode": 0, "RequiresRawData": false, "AnyAttributesSet": true,
            "XMin": x.lowerBound, "XMax": x.upperBound, "YMin": y.lowerBound, "YMax": y.upperBound,
            "DataRepState": ["ClassId": stateClass, "UserEntered": false, "Class_Version": stateVersion],
            "Class_Version": version
        ]) { _, value in value }.merging(fields) { _, value in value }
        return ["Key": type, "Value": value]
    }
}
