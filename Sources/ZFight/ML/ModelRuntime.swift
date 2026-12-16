import CoreML
import Foundation
import Observation

/// Models in memory. Nothing loads at launch; a model loads on first use and unloads
/// by the idle policy, or when the person asks. Unloading never deletes files.
@Observable
@MainActor
final class ModelRuntime {
    struct Loaded: Identifiable {
        let id: String
        let name: String
        let model: MLModel
        let units: MLComputeUnits
        var memory: UInt64
        var device: String
        var lastUsed: Date
        var busy: Bool = false
    }

    private(set) var loaded: [Loaded] = []
    private let store: ModelStore
    private let settings: AppSettings
    private var idleTimer: Timer?
    private var runTimes: [String: Double]

    init(store: ModelStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
        runTimes = (try? JSONDecoder().decode([String: Double].self, from: Data(contentsOf: AppPaths.stats))) ?? [:]
        idleTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.applyIdlePolicy() }
        }
    }

    var totalMemory: UInt64 { loaded.reduce(0) { $0 + $1.memory } }
    func isLoaded(_ id: String) -> Bool { loaded.contains { $0.id == id } }
    func isPinned(_ id: String) -> Bool { settings.stored.pinnedModels.contains(id) }

    func togglePin(_ id: String) {
        if isPinned(id) { settings.stored.pinnedModels.removeAll { $0 == id } }
        else { settings.stored.pinnedModels.append(id) }
    }

    func computeUnits(for info: ModelInfo) -> MLComputeUnits {
        switch settings.stored.device {
        case .auto: info.computeUnits == "cpuAndGPU" ? .cpuAndGPU : .all
        case .gpu: .cpuAndGPU
        case .neuralEngine: .cpuAndNeuralEngine
        case .cpu: .cpuOnly
        }
    }

    /// Returns the loaded model, loading it first when needed. `onLoading` fires only if a load happens.
    func model(for info: ModelInfo, onLoading: () -> Void) async throws -> MLModel {
        let units = computeUnits(for: info)
        if let i = loaded.firstIndex(where: { $0.id == info.id }) {
            if loaded[i].units == units {
                loaded[i].lastUsed = Date()
                return loaded[i].model
            }
            loaded.remove(at: i) // device preference changed: reload
        }
        onLoading()
        let before = currentMemoryFootprint()
        let config = MLModelConfiguration()
        config.computeUnits = units
        let url = store.compiledURL(info.id)
        let model = try await MLModel.load(contentsOf: url, configuration: config)
        try Task.checkCancellation()
        let after = currentMemoryFootprint()
        let entry = Loaded(id: info.id, name: info.name, model: model, units: units,
                           memory: after > before ? after - before : 0,
                           device: Self.label(for: units), lastUsed: Date())
        loaded.append(entry)
        Task { await self.detectDevice(id: info.id, url: url, config: config) }
        return model
    }

    func setBusy(_ id: String, _ busy: Bool) {
        guard let i = loaded.firstIndex(where: { $0.id == id }) else { return }
        loaded[i].busy = busy
        loaded[i].lastUsed = Date()
    }

    /// Records extra memory measured around a run.
    func addMemory(_ id: String, _ bytes: UInt64) {
        guard let i = loaded.firstIndex(where: { $0.id == id }) else { return }
        loaded[i].memory += bytes
    }

    func device(for id: String) -> String? { loaded.first { $0.id == id }?.device }

    func unload(_ id: String) {
        loaded.removeAll { $0.id == id }
    }

    func unloadAll() {
        loaded.removeAll()
    }

    /// Called after every job.
    func jobFinished(_ id: String, seconds: Double) {
        runTimes[id] = runTimes[id].map { $0 * 0.5 + seconds * 0.5 } ?? seconds
        if let data = try? JSONEncoder().encode(runTimes) { try? data.write(to: AppPaths.stats) }
        if settings.stored.idlePolicy == .afterEachJob, !isPinned(id) { unload(id) }
    }

    func estimatedSeconds(_ info: ModelInfo) -> Double { runTimes[info.id] ?? info.runSeconds }
    func hasMeasuredTime(_ id: String) -> Bool { runTimes[id] != nil }

    private func applyIdlePolicy() {
        guard settings.stored.idlePolicy == .afterMinutes else { return }
        let limit = TimeInterval(max(1, settings.stored.idleMinutes) * 60)
        let now = Date()
        loaded.removeAll { !$0.busy && !isPinned($0.id) && now.timeIntervalSince($0.lastUsed) > limit }
    }

    // MARK: Device

    static func label(for units: MLComputeUnits) -> String {
        switch units {
        case .cpuOnly: "CPU"
        case .cpuAndGPU: "GPU"
        case .cpuAndNeuralEngine: "Neural Engine"
        default: "Neural Engine"
        }
    }

    /// Asks Core ML which device runs most of the model's work.
    private func detectDevice(id: String, url: URL, config: MLModelConfiguration) async {
        guard let plan = try? await MLComputePlan.load(contentsOf: url, configuration: config),
              case let .program(program) = plan.modelStructure,
              let main = program.functions["main"] else { return }
        var weights: [String: Double] = [:]
        func visit(_ block: MLModelStructure.Program.Block) {
            for op in block.operations {
                if let usage = plan.deviceUsage(for: op) {
                    let w = plan.estimatedCost(of: op)?.weight ?? 0
                    let name: String = switch usage.preferred {
                    case .cpu: "CPU"
                    case .gpu: "GPU"
                    case .neuralEngine: "Neural Engine"
                    @unknown default: "CPU"
                    }
                    weights[name, default: 0] += w
                }
                op.blocks.forEach(visit)
            }
        }
        visit(main.block)
        guard let best = weights.max(by: { $0.value < $1.value })?.key,
              let i = loaded.firstIndex(where: { $0.id == id }) else { return }
        loaded[i].device = best
    }
}
