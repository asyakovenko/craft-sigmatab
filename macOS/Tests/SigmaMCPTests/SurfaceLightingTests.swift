import simd
import XCTest
@testable import SigmaCore
@testable import CraftSigmaTab

final class SurfaceLightingTests: XCTestCase {
    private let base = SIMD3<Double>(0.26, 0.58, 0.43)
    private let white = SIMD3<Double>(repeating: 1)

    private func makeCamera(aspect: SIMD3<Double>, rotation: SIMD3<Double> = .zero) -> ScatterPlot3D.Camera {
        var settings = ScatterPlot3D.Settings()
        settings.aspect = aspect
        return ScatterPlot3D.Camera(settings: settings, rotation: rotation)
    }

    private func assertVector(_ actual: SIMD3<Double>, _ expected: SIMD3<Double>, accuracy: Double = 1e-12,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.x, expected.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.z, expected.z, accuracy: accuracy, file: file, line: line)
    }

    private func assertFinite(_ value: SIMD3<Double>, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(value.x.isFinite && value.y.isFinite && value.z.isFinite,
                      "\(value)", file: file, line: line)
    }

    private func luminance(_ value: SIMD3<Double>) -> Double {
        0.2126 * value.x + 0.7152 * value.y + 0.0722 * value.z
    }

    func testWorldNormalsRespectAspectForPlanarFace() {
        let corners = [
            SIMD3<Double>(0, 0, 0),
            SIMD3<Double>(1, 0, 0.5),
            SIMD3<Double>(0, 1, 0.5),
            SIMD3<Double>(1, 1, 1)
        ]
        let cases: [(SIMD3<Double>, SIMD3<Double>)] = [
            (SIMD3<Double>(3, 3, 2), simd_normalize(SIMD3<Double>(-1, -1, 3))),
            (SIMD3<Double>(1, 1, 1), simd_normalize(SIMD3<Double>(-1, -1, 2))),
            (SIMD3<Double>(6, 2, 1), simd_normalize(SIMD3<Double>(-1, -3, 12)))
        ]
        var normals: [SIMD3<Double>] = []
        for (aspect, expected) in cases {
            let camera = makeCamera(aspect: aspect)
            let world = corners.map { camera.world($0) }
            let normal = SurfaceLighting.normal(a: world[0], b: world[1], c: world[2], d: world[3])
            assertVector(normal, expected)
            XCTAssertEqual(simd_length(normal), 1, accuracy: 1e-12)
            normals.append(normal)
        }
        XCTAssertGreaterThan(simd_length(normals[0] - normals[1]), 0.05)
        XCTAssertGreaterThan(simd_length(normals[1] - normals[2]), 0.05)

        var omittedAspect = ScatterPlot3D.Settings()
        omittedAspect.aspect = nil
        omittedAspect.axes[0].minimum = 0
        omittedAspect.axes[0].maximum = 6
        omittedAspect.axes[1].minimum = 0
        omittedAspect.axes[1].maximum = 2
        omittedAspect.axes[2].minimum = 0
        omittedAspect.axes[2].maximum = 1
        let fallbackCamera = ScatterPlot3D.Camera(settings: omittedAspect)
        let fallbackWorld = corners.map { fallbackCamera.world($0) }
        let fallbackNormal = SurfaceLighting.normal(a: fallbackWorld[0], b: fallbackWorld[1],
                                                   c: fallbackWorld[2], d: fallbackWorld[3])
        assertVector(fallbackNormal, simd_normalize(SIMD3<Double>(-1, -3, 12)))
    }

    func testDegenerateInputsStayFiniteAndUseSafeFallbacks() {
        let p = SIMD3<Double>(0.25, 0.75, 0.5)
        XCTAssertEqual(SurfaceLighting.normal(a: p, b: p, c: p, d: p), SIMD3<Double>(0, 0, 1))
        let nan = SIMD3<Double>(.nan, 0, 0)
        XCTAssertEqual(SurfaceLighting.normal(a: nan, b: nan, c: nan, d: nan), SIMD3<Double>(0, 0, 1))
        let infinite = SIMD3<Double>(.infinity, 0, 0)
        XCTAssertEqual(SurfaceLighting.normal(a: infinite, b: p, c: p, d: p), SIMD3<Double>(0, 0, 1))

        let normal = SIMD3<Double>(0, 0, 1)
        let eye = SIMD3<Double>(0, 0, 3)
        let light = SurfaceLighting.Light(position: SIMD3<Double>(0, 0, 2), color: white)
        let ambient = base * 0.34
        let zeroLight = SurfaceLighting.shade(center: .zero, normal: normal, eye: eye, base: base,
                                             brightness: 50,
                                             lights: [SurfaceLighting.Light(position: .zero, color: white)])
        assertVector(zeroLight, ambient)
        let nanLight = SurfaceLighting.shade(center: .zero, normal: normal, eye: eye, base: base,
                                            brightness: 50,
                                            lights: [SurfaceLighting.Light(position: SIMD3<Double>(.nan, 0, 0),
                                                                           color: white)])
        assertVector(nanLight, ambient)
        let zeroCamera = SurfaceLighting.shade(center: .zero, normal: normal, eye: .zero, base: base,
                                               brightness: 50, lights: [light])
        assertFinite(zeroCamera)
        let zeroNormal = SurfaceLighting.shade(center: .zero, normal: .zero, eye: eye, base: base,
                                               brightness: 50, lights: [light])
        assertFinite(zeroNormal)
        let nanNormal = SurfaceLighting.shade(center: .zero, normal: SIMD3<Double>(.nan, .nan, .nan),
                                              eye: eye, base: base, brightness: 50, lights: [light])
        assertFinite(nanNormal)
    }

    func testPlanarLightingChangesWithFacePositionAndLightColor() {
        let camera = makeCamera(aspect: SIMD3<Double>(3, 3, 2))
        func surface(_ ux: Double, _ uy: Double) -> SIMD3<Double> {
            camera.world(SIMD3<Double>(ux, uy, (ux + uy) / 2))
        }
        let normal = SurfaceLighting.normal(a: surface(0, 0), b: surface(1, 0),
                                            c: surface(0, 1), d: surface(1, 1))
        let lights = [
            SurfaceLighting.Light(position: SIMD3<Double>(0, 1, 1), color: white),
            SurfaceLighting.Light(position: SIMD3<Double>(0, 0, -1),
                                  color: SIMD3<Double>(repeating: 81.0 / 255))
        ]
        let dark = SurfaceLighting.shade(center: surface(0.06, 0.06), normal: normal, eye: camera.eye,
                                         base: base, brightness: 50, lights: lights)
        let bright = SurfaceLighting.shade(center: surface(0.85, 0.46), normal: normal, eye: camera.eye,
                                           base: base, brightness: 50, lights: lights)
        assertFinite(dark)
        assertFinite(bright)
        XCTAssertGreaterThan(luminance(bright), luminance(dark) + 0.1)
        XCTAssertGreaterThan(bright.y, dark.y)

        let grayLight = SurfaceLighting.Light(position: SIMD3<Double>(0, 1, 1),
                                              color: SIMD3<Double>(repeating: 81.0 / 255))
        let whiteLight = SurfaceLighting.Light(position: SIMD3<Double>(0, 1, 1), color: white)
        let gray = SurfaceLighting.shade(center: surface(0.5, 0.5), normal: normal, eye: camera.eye,
                                         base: base, brightness: 50, lights: [grayLight])
        let lit = SurfaceLighting.shade(center: surface(0.5, 0.5), normal: normal, eye: camera.eye,
                                        base: base, brightness: 50, lights: [whiteLight])
        assertFinite(gray)
        assertFinite(lit)
        XCTAssertGreaterThan(luminance(lit), luminance(gray))
        XCTAssertGreaterThan(lit.y, gray.y)
    }

    func testCameraRotationChangesEyeAndHighlightAndBackSideIsLit() {
        var settings = ScatterPlot3D.Settings()
        settings.aspect = SIMD3<Double>(3, 3, 2)
        let front = ScatterPlot3D.Camera(settings: settings)
        let yaw = Double.pi / 2
        let rotated = ScatterPlot3D.Camera(settings: settings, rotation: SIMD3<Double>(0, 0, yaw))
        let expectedEye = simd_quatd(angle: yaw, axis: SIMD3<Double>(0, 0, 1)).act(settings.position)
        assertVector(rotated.eye, expectedEye)
        XCTAssertEqual(simd_length(rotated.eye), simd_length(settings.position), accuracy: 1e-12)
        XCTAssertGreaterThan(simd_length(rotated.eye - front.eye), 1)

        let normal = SIMD3<Double>(0, 0, 1)
        let light = SurfaceLighting.Light(position: SIMD3<Double>(0, 1, 1), color: white)
        let frontRGB = SurfaceLighting.shade(center: .zero, normal: normal, eye: front.eye,
                                             base: base, brightness: 50, lights: [light])
        let rotatedRGB = SurfaceLighting.shade(center: .zero, normal: normal, eye: rotated.eye,
                                               base: base, brightness: 50, lights: [light])
        assertFinite(frontRGB)
        assertFinite(rotatedRGB)
        XCTAssertGreaterThan(abs(luminance(frontRGB) - luminance(rotatedRGB)), 0.01)

        let tilted = ScatterPlot3D.Camera(settings: settings, rotation: SIMD3<Double>(0.3, 0.4, 0.5))
        XCTAssertEqual(simd_length(tilted.eye), simd_length(settings.position), accuracy: 1e-12)
        let tiltedRGB = SurfaceLighting.shade(center: .zero, normal: normal, eye: tilted.eye,
                                              base: base, brightness: 50, lights: [light])
        assertFinite(tiltedRGB)

        let below = SurfaceLighting.shade(center: .zero, normal: normal, eye: SIMD3<Double>(0, 0, -3),
                                          base: base, brightness: 50,
                                          lights: [SurfaceLighting.Light(position: SIMD3<Double>(0, 0, -2),
                                                                         color: white)])
        assertFinite(below)
        XCTAssertGreaterThan(luminance(below), luminance(base * 0.34) + 0.1)
    }

    func testBrightnessAndEmptyLightsKeepAmbientBase() {
        let normal = SIMD3<Double>(0, 0, 1)
        let eye = SIMD3<Double>(0, 0, 3)
        let light = SurfaceLighting.Light(position: SIMD3<Double>(0, 0, 2), color: white)
        let ambient = base * 0.34
        let zero = SurfaceLighting.shade(center: .zero, normal: normal, eye: eye, base: base,
                                         brightness: 0, lights: [light])
        let empty = SurfaceLighting.shade(center: .zero, normal: normal, eye: eye, base: base,
                                          brightness: 100, lights: [])
        assertVector(zero, ambient)
        assertVector(empty, ambient)
        let half = SurfaceLighting.shade(center: .zero, normal: normal, eye: eye, base: base,
                                         brightness: 50, lights: [light])
        let full = SurfaceLighting.shade(center: .zero, normal: normal, eye: eye, base: base,
                                         brightness: 100, lights: [light])
        assertFinite(half)
        assertFinite(full)
        XCTAssertGreaterThan(luminance(full), luminance(half))
        XCTAssertGreaterThan(luminance(half), luminance(ambient))
    }
}
