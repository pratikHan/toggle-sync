import Foundation
import Testing

@testable import ToggleSync

/// The real engine, real tasks, and a server that answers in a random order across items, with
/// some transient failures. Fewer runs than the simulation, because each one uses real
/// concurrency.
@Suite(.timeLimit(.minutes(1))) @MainActor struct EngineFuzzTests {
    @Test(arguments: 1...40)
    func everyItemEndsWithItsLastTap(seed: UInt64) async {
        var rng = SplitMix64(seed: seed)
        let ids = ["a", "b", "c"]
        let h = EngineHarness(configure: {
            $0.backoff = .constant(.zero)
            $0.maxAttempts = 1_000
        })
        for id in ids.dropFirst() {
            h.seed(id)
        }
        var serverValues = Dictionary(uniqueKeysWithValues: ids.map { ($0, false) })
        var lastTaps = serverValues
        var tapsLeft = Int.random(in: 5...20, using: &rng)

        func openCalls() -> [Int] {
            (0..<h.server.callCount).filter { !h.server[$0].isAnswered }
        }

        func answer(_ index: Int, failing: Bool) {
            let call = h.server[index]
            if failing {
                h.server.fail(index, URLError(.notConnectedToInternet))
            } else {
                serverValues[call.id] = call.value
                h.server.succeed(index)
            }
        }

        while tapsLeft > 0 || !openCalls().isEmpty {
            let open = openCalls()
            // One request per item, however the answers are ordered.
            #expect(Set(open.map { h.server[$0].id }).count == open.count)

            if tapsLeft > 0 && (open.isEmpty || Bool.random(using: &rng)) {
                let id = ids.randomElement(using: &rng) ?? "a"
                let value = Bool.random(using: &rng)
                lastTaps[id] = value
                tapsLeft -= 1
                h.tap(value, id)
            } else if let index = open.randomElement(using: &rng) {
                answer(index, failing: Int.random(in: 0..<5, using: &rng) == 0)
            }
            for _ in 0..<3 {
                await Task.yield()
            }
            if tapsLeft == 0 {
                await waitUntil { !openCalls().isEmpty || ids.allSatisfy { h.engine[$0]?.isBusy == false } }
            }
        }

        for id in ids {
            let state = h.engine[id]
            #expect(state?.status == .synced, "seed \(seed), item \(id)")
            #expect(state?.desired == lastTaps[id], "seed \(seed), item \(id)")
            #expect(serverValues[id] == lastTaps[id], "seed \(seed), item \(id)")
        }
    }
}
