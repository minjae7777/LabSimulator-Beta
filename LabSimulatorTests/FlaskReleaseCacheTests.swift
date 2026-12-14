import ChemCore
import Foundation
import SwiftData
import RealityKit
import Testing
@testable import LabSimulator

@MainActor struct FlaskReleaseCacheTests {
    @Test func validatesDownloadsAndKeepsTheLastGoodRelease() async throws {
        let configuration = FlaskReleaseCache.Configuration(
            endpoint: URL(string: "https://aaaaaaaaaaaaaaaaaaaa.supabase.co")!, publicKey: "test",
            accessToken: "test", owner: UUID(), channel: "staging", build: 1
        )
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try modelData("Erlenmeyer250mL")
        let revised = try modelData("FlaskReleaseFixture", bundle: Bundle(for: FlaskFixtureBundle.self))
        let missingNodes = try modelData("Beaker")
        var published = try Payload(generation: 1, model: original)
        var modelRequests = 0
        var expectedToken = "test"
        let cache = FlaskReleaseCache(configuration: configuration, root: root) { request, limit in
            let path = try #require(request.url?.path)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(expectedToken)")
            if path.hasSuffix("/get_active_release") {
                #expect(request.httpMethod == "POST")
                #expect(request.value(forHTTPHeaderField: "Content-Profile") == "api")
                let body = try #require(request.httpBody)
                #expect(try JSONDecoder().decode([String: String].self, from: body)["p_channel"] == "staging")
                return published.release
            }
            if path.hasSuffix("/manifest.json") { return published.manifest }
            #expect(path == "/storage/v1/object/authenticated/lab-content/\(published.modelPath)")
            #expect(limit == published.model.count)
            modelRequests += 1
            return try published.download.get()
        }

        await cache.refresh()
        let first = try #require(cache.snapshot)
        let originalURL = try #require(cache.modelURL)
        #expect(first.generation == 1)
        #expect(first.sha256 == FlaskReleaseCache.hash(original))

        expectedToken = "renewed"
        cache.updateAccessToken(expectedToken)

        var corrupted = revised
        corrupted[corrupted.startIndex] ^= 1
        published = try Payload(generation: 2, model: revised, download: .success(corrupted))
        await cache.refresh()
        #expect(cache.snapshot == first)

        published = try Payload(generation: 2, model: missingNodes)
        await cache.refresh()
        #expect(cache.snapshot == first)

        published = try Payload(generation: 2, model: revised, download: .failure(URLError(.networkConnectionLost)))
        await cache.refresh()
        #expect(cache.snapshot == first)

        published = try Payload(generation: 2, model: revised, invalidPath: true)
        let beforeInvalidPath = modelRequests
        await cache.refresh()
        #expect(cache.snapshot == first)
        #expect(modelRequests == beforeInvalidPath)

        published = try Payload(generation: 2, model: revised, wrongManifestHash: true)
        await cache.refresh()
        #expect(cache.snapshot == first)

        published = try Payload(generation: 2, model: revised)
        await cache.refresh()
        #expect(cache.snapshot?.generation == 2)
        try await assertModelOnBothPaths(cache.modelURL, graduation: "PhaseBTestGraduation")
        let oldBench = LabBenchScene()
        await oldBench.load(capacity: 25, flaskURL: originalURL)
        #expect(oldBench.root.findEntity(named: "Mark100") != nil)
        #expect(oldBench.root.findEntity(named: "PhaseBTestGraduation") == nil)

        let reloaded = FlaskReleaseCache(configuration: configuration, root: root) { _, _ in
            throw URLError(.notConnectedToInternet)
        }
        await reloaded.refresh()
        #expect(reloaded.snapshot == cache.snapshot)
        let otherOwner = FlaskReleaseCache.Configuration(
            endpoint: configuration.endpoint, publicKey: "test", accessToken: "test",
            owner: UUID(), channel: "development", build: 1
        )
        #expect(FlaskReleaseCache(configuration: otherOwner, root: root).modelURL == nil)
        try await assertModelOnBothPaths(reloaded.modelURL, graduation: "PhaseBTestGraduation")

        let beforeRollback = modelRequests
        published = try Payload(generation: 3, model: original, releaseID: first.releaseID)
        await cache.refresh()
        #expect(cache.snapshot?.generation == 3)
        #expect(cache.snapshot?.releaseID == first.releaseID)
        #expect(modelRequests == beforeRollback)
        try await assertModelOnBothPaths(cache.modelURL, graduation: "Mark100")

        published = try Payload(generation: 2, model: revised)
        await cache.refresh()
        #expect(cache.snapshot?.generation == 3)
    }

    @Test func rejectsUnsupportedKHPContent() throws {
        let (package, template) = try khpFixture()
        let release = UUID()
        let valid = try KHPPackage.validate(JSONSerialization.data(withJSONObject: package),
                                            templateData: JSONSerialization.data(withJSONObject: template),
                                            releaseID: release)
        let conditions = try valid.package.simulationConditions()
        #expect(conditions.sampleML == 40)
        #expect(conditions.actualKHPMass == 0.4)
        #expect(conditions.baseMolarity == 0.120)
        #expect(valid.template.version == 2)
        for (key, value) in [("engine_version", 2 as Any), ("reagent_ids", ["khp", "naoh", "water", "wrong"]),
                             ("model_ids", ["Burette", "BuretteStand", "Beaker"])] {
            var bad = package
            bad[key] = value
            #expect(throws: (any Error).self) {
                try KHPPackage.validate(JSONSerialization.data(withJSONObject: bad),
                                        templateData: JSONSerialization.data(withJSONObject: template), releaseID: release)
            }
        }
        for (name, key, value) in [("khp_mass", "unit", "mL" as Any), ("khp_mass", "value", 10.0)] {
            var bad = package
            var conditions = try #require(package["conditions"] as? [String: [String: Any]])
            conditions[name]?[key] = value
            bad["conditions"] = conditions
            #expect(throws: (any Error).self) {
                try KHPPackage.validate(JSONSerialization.data(withJSONObject: bad),
                                        templateData: JSONSerialization.data(withJSONObject: template), releaseID: release)
            }
        }
        var badTemplate = template
        var contents = try #require(template["templates"] as? [[String: Any]])
        var derived = try #require(contents[0]["derived"] as? [[String: Any]])
        derived[0]["formula"] = "arithmetic.ratio"
        contents[0]["derived"] = derived
        badTemplate["templates"] = contents
        #expect(throws: (any Error).self) {
            try KHPPackage.validate(JSONSerialization.data(withJSONObject: package),
                                    templateData: JSONSerialization.data(withJSONObject: badTemplate), releaseID: release)
        }
    }

    private func khpFixture() throws -> ([String: Any], [String: Any]) {
        func condition(_ value: Double, _ unit: String) -> [String: Any] {
            ["value": value, "unit": unit, "source": "appDefault", "source_detail": "연습 조건"]
        }
        let base = try #require(try AnalysisTemplateCatalog.load().templates.first { $0.week == 4 })
        var template = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(base)) as? [String: Any])
        template["version"] = 2
        template["basis"] = "연습 템플릿"
        let package: [String: Any] = [
            "schema_version": 1, "experiment_id": "khp-naoh", "experiment_version": 2,
            "engine_id": "acidBaseTitration", "engine_version": 1,
            "conditions": ["sample_volume": condition(40, "mL"), "khp_mass": condition(0.4, "g"),
                           "base_concentration": condition(0.120, "M"), "burette_capacity": condition(25, "mL")],
            "steps": KHPPackage.stepKinds.map { ["kind": $0, "instruction": $0] },
            "reagent_ids": ["khp", "naoh", "water", "phenolphthalein"],
            "model_ids": ["Burette", "BuretteStand", "Erlenmeyer250mL"],
            "template": ["logical_id": "templates", "version": 2], "procedure_source": "연습 절차"
        ]
        return (package, ["schemaVersion": 1, "templates": [template]])
    }

    #if os(macOS)
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LAB_PHASE_B_LIVE_SPEC"] != nil))
    func liveSupabaseUpdatesBothModelsAndRollsBack() async throws {
        let specPath = try #require(ProcessInfo.processInfo.environment["LAB_PHASE_B_LIVE_SPEC"])
        let specURL = URL(filePath: specPath)
        let spec = try JSONDecoder().decode(LiveSpec.self, from: Data(contentsOf: specURL))
        let signals = specURL.deletingLastPathComponent()
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let configuration = FlaskReleaseCache.Configuration(
            endpoint: spec.endpoint, publicKey: spec.publicKey,
            accessToken: spec.token, owner: spec.owner, channel: spec.channel, build: 1
        )
        let cache = FlaskReleaseCache(configuration: configuration, root: root)
        await cache.refresh()
        let first = try #require(cache.snapshot)
        let initialURL = try #require(cache.modelURL)
        try await assertModelOnBothPaths(initialURL, graduation: "Mark100")

        try await awaitPublisher("publish", in: signals)
        await cache.refresh()
        let second = try #require(cache.snapshot)
        #expect(second.generation == first.generation + 1)
        #expect(second.sha256 != first.sha256)
        try await assertModelOnBothPaths(cache.modelURL, graduation: "PhaseBBlueMark100")
        let inProgress = LabBenchScene()
        await inProgress.load(capacity: 25, flaskURL: initialURL)
        #expect(inProgress.root.findEntity(named: "PhaseBBlueMark100") == nil)

        try await awaitPublisher("rollback", in: signals)
        await cache.refresh()
        #expect(cache.snapshot?.generation == second.generation + 1)
        #expect(cache.snapshot?.releaseID == first.releaseID)
        try await assertModelOnBothPaths(cache.modelURL, graduation: "Mark100")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LAB_PHASE_C_LIVE_SPEC"] != nil))
    func liveKHPUpdatePreservesEarlierRecords() async throws {
        let specPath = try #require(ProcessInfo.processInfo.environment["LAB_PHASE_C_LIVE_SPEC"])
        let specURL = URL(filePath: specPath)
        let spec = try JSONDecoder().decode(LiveSpec.self, from: Data(contentsOf: specURL))
        let signals = specURL.deletingLastPathComponent()
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let endpoint = spec.endpoint
        let configuration = FlaskReleaseCache.Configuration(endpoint: endpoint, publicKey: spec.publicKey,
            accessToken: spec.token, owner: spec.owner, channel: spec.channel, build: 2)
        let cache = FlaskReleaseCache(configuration: configuration, root: root)
        await cache.refresh()
        let original = try #require(cache.snapshot)
        #expect(cache.khp == nil)
        let pinned = SimulationScenario.standardization.defaultConditions
        let bundled = try AnalysisTemplateCatalog.load().templates
        let reagents = try CatalogLoader.reagents()
        let baseline = try #require(bundled.first { $0.week == 4 })
        let container = try ModelContainer(for: MeasurementSession.self, SimulationRun.self, ExperimentProgress.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let earlier = try MeasurementSession.capturing(title: "이전", template: baseline, content: nil)
        context.insert(earlier)
        try context.save()

        try await awaitPublisher("publish", in: signals)
        await cache.refresh()
        let active = try #require(cache.khp)
        #expect(cache.snapshot?.generation == original.generation + 1)
        #expect(cache.snapshot?.sha256 == original.sha256)
        #expect(active.package.steps.first?.instruction.contains("0.120") == true)
        let conditions = try active.package.simulationConditions()
        #expect(conditions.sampleML == 40)
        #expect(conditions.actualKHPMass == 0.4)
        #expect(conditions.baseMolarity == 0.120)
        let reagent = try #require(reagents.reagents.first { $0.id == "khp" })
        let originalCurve = try SimulationScenario.standardization.curve(pinned, reagent: reagent)
        let updatedCurve = try SimulationScenario.standardization.curve(conditions, reagent: reagent)
        #expect(originalCurve.equivalenceML > updatedCurve.equivalenceML)

        let next = try MeasurementSession.capturing(title: "신규", template: active.template, content: active)
        context.insert(next)
        try context.save()
        try SimulationRun.finish(scenario: .standardization, conditions: pinned, indicator: .phenolphthalein,
                                 errors: TitrationErrors(), dropML: 0.05, endpointML: 24.5, userReadingML: 24.5, in: context)
        try SimulationRun.finish(scenario: .standardization, conditions: conditions, indicator: .phenolphthalein,
                                 errors: TitrationErrors(), dropML: 0.05, endpointML: 16.4, userReadingML: 16.4,
                                 content: active, in: context)
        let runs = try context.fetch(FetchDescriptor<SimulationRun>())
        let priorRun = try #require(runs.first { $0.releaseID == nil })
        let newRun = try #require(runs.first { $0.releaseID == active.releaseID })
        let priorValues = try #require(JSONSerialization.jsonObject(with: priorRun.conditionsData) as? [String: Any])
        let newValues = try #require(JSONSerialization.jsonObject(with: newRun.conditionsData) as? [String: Any])
        #expect(priorValues["khpMass"] as? Double == 0.5)
        #expect(newValues["khpMass"] as? Double == 0.4)
        #expect(newRun.engineVersion == 1)
        #expect(newRun.kindRaw == "simulated")

        let offline = FlaskReleaseCache(configuration: configuration, root: root) { _, _ in
            throw URLError(.notConnectedToInternet)
        }
        await offline.refresh()
        #expect(offline.khp?.releaseID == active.releaseID)
        let olderBuild = FlaskReleaseCache(configuration: .init(endpoint: endpoint, publicKey: spec.publicKey,
            accessToken: spec.token, owner: spec.owner, channel: spec.channel, build: 1), root: root)
        await olderBuild.refresh()
        #expect(olderBuild.khp == nil)
        #expect(olderBuild.snapshot == nil)

        try await awaitPublisher("rollback", in: signals)
        await cache.refresh()
        #expect(cache.khp == nil)
        #expect(cache.snapshot?.generation == original.generation + 2)
        #expect(earlier.analysisSnapshot(templates: bundled, reagents: reagents)?.0.version == 1)
        #expect(next.analysisSnapshot(templates: bundled, reagents: reagents)?.0.version == 2)
        #expect(next.releaseID == active.releaseID)
        #expect(next.reagentData != nil)
    }

    private func awaitPublisher(_ action: String, in directory: URL) async throws {
        let response = directory.appending(path: "\(action).done")
        try Data().write(to: directory.appending(path: "\(action).request"), options: .atomic)
        let deadline = ContinuousClock.now + .seconds(45)
        while !FileManager.default.fileExists(atPath: response.path) {
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private struct LiveSpec: Decodable {
        let endpoint: URL
        let channel: String
        let publicKey: String
        let token: String
        let owner: UUID
    }
    #endif

    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func modelData(_ name: String, bundle: Bundle = .main) throws -> Data {
        try Data(contentsOf: #require(bundle.url(forResource: name, withExtension: "usdz")))
    }

    private func assertModelOnBothPaths(_ url: URL?, graduation: String) async throws {
        let url = try #require(url)
        let cabinet = await LabBenchScene.load(FlaskReleaseCache.modelID, glassParts: ["GlassBody"], remoteURL: url)
        #expect(cabinet?.findEntity(named: graduation) != nil)
        let bench = LabBenchScene()
        await bench.load(capacity: 25, flaskURL: url)
        #expect(bench.root.findEntity(named: graduation) != nil)
    }

    private struct Payload {
        let release: Data
        let manifest: Data
        let model: Data
        let modelPath: String
        let download: Result<Data, URLError>

        init(generation: Int, model: Data, releaseID: UUID = UUID(), download: Result<Data, URLError>? = nil,
             invalidPath: Bool = false, wrongManifestHash: Bool = false) throws {
            self.model = model
            self.download = download ?? .success(model)
            let sha = FlaskReleaseCache.hash(model)
            let id = releaseID.uuidString.lowercased()
            modelPath = "objects/\(sha)/Erlenmeyer250mL.usdz"
            manifest = try JSONSerialization.data(withJSONObject: [
                "release_id": id, "schema_version": 1, "objects": [[
                    "logical_id": "Erlenmeyer250mL", "kind": "model",
                    "storage_path": invalidPath ? "https://example.test/model.usdz" : modelPath,
                    "byte_count": model.count, "sha256": sha, "required_nodes": FlaskReleaseCache.requiredNodes
                ]]
            ])
            release = try JSONSerialization.data(withJSONObject: [[
                "release_id": id, "generation": generation, "schema_version": 1, "min_app_build": 1,
                "engine_requirements": [:], "manifest_path": "releases/\(id)/manifest.json",
                "manifest_sha256": wrongManifestHash ? String(repeating: "0", count: 64) : FlaskReleaseCache.hash(manifest)
            ]])
        }
    }
}

private final class FlaskFixtureBundle {}
