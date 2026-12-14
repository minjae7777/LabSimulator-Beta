import ChemCore
import Foundation
import Testing
@testable import LabSimulator

struct VolumetricSimulatorTests {
    private let rho = 0.99705

    @Test func reportFixturesReproduceTable2() throws {
        let cases: [(VolumetricTool, [Double], String, String, String)] = [
            (.pipette, [9.8, 9.9, 10.0, 10.1, 10.2], "10.03", "0.16", "1.58"),
            (.burette, [9.9, 9.9, 10.0, 10.1, 10.1], "10.03", "0.10", "1.00"),
            (.flask, [49.7, 49.9, 50.1], "50.05", "0.20", "0.40"),
        ]
        for (tool, masses, mean, sd, rsd) in cases {
            let summary = try VolumetricSummary(massesG: masses, densityGramsPerML: rho)
            #expect(try formatFixed(summary.meanML, decimals: 2) == mean)
            #expect(try formatFixed(summary.sdML, decimals: 2) == sd)
            #expect(try formatFixed(summary.rsdPercent, decimals: 2) == rsd)
            #expect(masses.count == tool.trialCount)
        }
    }

    @Test func sameSeedGivesSameTrial() {
        for tool in VolumetricTool.allCases {
            let a = (0..<5).map { VolumetricPhysics.trueVolumeML(tool, trial: $0, levelMM: 0.3) }
            let b = (0..<5).map { VolumetricPhysics.trueVolumeML(tool, trial: $0, levelMM: 0.3) }
            #expect(a == b)
        }
    }

    @Test func fillLevelDeterminesBalanceReading() {
        let tool = VolumetricTool.flask
        let low = VolumetricPhysics.trueVolumeML(tool, trial: 0, levelMM: -2)
        let high = VolumetricPhysics.trueVolumeML(tool, trial: 0, levelMM: 2)
        #expect(abs((high - low) - 4 * tool.mlPerMM) < 1e-12)
        let lowReading = VolumetricPhysics.balanceReading(massG: low * rho)
        let highReading = VolumetricPhysics.balanceReading(massG: high * rho)
        #expect(highReading > lowReading)
        #expect(abs(lowReading * 10 - (lowReading * 10).rounded()) < 1e-9)
    }
}
