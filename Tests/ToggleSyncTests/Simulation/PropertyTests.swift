import Foundation
import Testing

@testable import ToggleSync

/// Thousands of random tap sequences against random network behaviour, each checked against the
/// rules after every event. Runs are seeded, so a failure names a seed that replays it exactly:
///
///     TOGGLESYNC_SEED=1234 swift test --filter PropertyTests
///
/// `TOGGLESYNC_RUNS=200000` runs a longer sweep.
@Suite struct PropertyTests {
    @Test func healthyNetworkAlwaysEndsWithTheLastTap() {
        check(healthy: true, firstSeed: 1)
    }

    @Test func faultyNetworkNeverBreaksTheRules() {
        check(healthy: false, firstSeed: 1_000_000_001)
    }

    private func check(healthy: Bool, firstSeed: UInt64) {
        let environment = ProcessInfo.processInfo.environment
        let runs = environment["TOGGLESYNC_RUNS"].flatMap(UInt64.init) ?? 10_000
        let replay = environment["TOGGLESYNC_SEED"].flatMap(UInt64.init)
        for seed in replay.map({ [$0] }) ?? Array(firstSeed..<firstSeed + runs) {
            var simulation = Simulation(seed: seed, healthy: healthy)
            simulation.run()
            guard simulation.violations.isEmpty else {
                Issue.record(
                    """
                    Seed \(seed) broke a rule: \(simulation.violations.joined(separator: "; "))
                    Setup: \(simulation.setup)
                    Trace:
                    \(simulation.trace.suffix(40).joined(separator: "\n"))
                    """
                )
                return
            }
        }
    }
}
