// LatestWinsWriter on its own (D-96): latest-wins with one write in flight per key, the interval between writes
// (also across pumps), release, and what `stopReporting` still sends. Gated sends and a gated interval sleep; no
// wall-clock assertions.

@testable import FlowUI
import Testing

/// A main-actor gate: `wait()` suspends until the test calls `open()`, oldest first.
@MainActor
final class TestGate {
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var count: Int {
        waiters.count
    }

    func wait() async {
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        if !waiters.isEmpty {
            waiters.removeFirst().resume()
        }
    }

    func openAll() {
        while !waiters.isEmpty {
            open()
        }
    }
}

@MainActor
struct LatestWinsWriterTests {
    @Test func replacesTheWaitingValueAndKeepsOneInFlight() async {
        let writer = LatestWinsWriter<String, Int>(interval: .zero)
        let gate = TestGate()
        var sent: [Int] = []
        var inFlight = 0
        var maxInFlight = 0
        writer.send = { _, value, _ in
            inFlight += 1
            maxInFlight = max(maxInFlight, inFlight)
            await gate.wait()
            sent.append(value)
            inFlight -= 1
            return .sent
        }
        writer.submit(1, for: "k")
        await until("1 in flight") { gate.count == 1 }
        for value in 2 ... 10 {
            writer.submit(value, for: "k")
        }
        writer.finish(10, for: "k")
        gate.open()
        await until("10 in flight") { gate.count == 1 && sent == [1] }
        gate.open()
        await until("idle") { !writer.hasActivePumps }
        #expect(sent == [1, 10])
        #expect(maxInFlight == 1)
        gate.openAll()
    }

    @Test func aFailureDropsTheWaitingValue() async {
        let writer = LatestWinsWriter<String, Int>(interval: .zero)
        let gate = TestGate()
        var sent: [Int] = []
        writer.send = { _, value, _ in
            await gate.wait()
            sent.append(value)
            return .failed
        }
        writer.submit(1, for: "k")
        await until("1 in flight") { gate.count == 1 }
        writer.submit(2, for: "k")
        gate.open()
        await until("idle after the failure") { !writer.hasActivePumps }
        #expect(sent == [1])
        // After a failure the same value can be sent again on release.
        writer.finish(1, for: "k")
        #expect(writer.isActive("k"))
        await until("1 in flight again") { gate.count == 1 }
        gate.open()
        await until("idle") { !writer.hasActivePumps }
        #expect(sent == [1, 1])
        gate.openAll()
    }

    @Test func consecutiveWritesWaitOutTheInterval() async {
        // The interval sleep goes through the `sleep` seam, so the test sees what was asked for and decides when
        // it ends; an hour-long interval means some of it always remains, however loaded the machine.
        let sendGate = TestGate()
        let sleepGate = TestGate()
        var slept: [Duration] = []
        let writer = LatestWinsWriter<String, Int>(interval: .seconds(3600)) { duration in
            slept.append(duration)
            await sleepGate.wait()
        }
        var sent: [Int] = []
        writer.send = { _, value, _ in
            await sendGate.wait()
            sent.append(value)
            return .sent
        }
        writer.submit(1, for: "k")
        await until("1 in flight") { sendGate.count == 1 }
        writer.submit(2, for: "k")
        sendGate.open()
        await until("the interval sleep") { sleepGate.count == 1 }
        #expect(sent == [1])
        #expect(slept.count == 1)
        #expect(slept.first.map { $0 > .seconds(3500) && $0 <= .seconds(3600) } == true)
        // A newer value during the pause replaces 2: the value is read after the pause.
        writer.submit(3, for: "k")
        sleepGate.open()
        await until("3 in flight") { sendGate.count == 1 }
        sendGate.open()
        await until("idle") { !writer.hasActivePumps }
        #expect(sent == [1, 3])
        sendGate.openAll()
        sleepGate.openAll()
    }

    @Test func aNewPumpWaitsOutTheRestOfTheInterval() async {
        // Review 2026-11-05: the interval was kept per pump, so a slow drag on a fast device wrote every value.
        let sleepGate = TestGate()
        var slept: [Duration] = []
        let writer = LatestWinsWriter<String, Int>(interval: .seconds(3600)) { duration in
            slept.append(duration)
            await sleepGate.wait()
        }
        var sent: [Int] = []
        var drained: [Int] = []
        writer.send = { _, value, _ in
            sent.append(value)
            return .sent
        }
        writer.drained = { _, value in drained.append(value) }
        writer.submit(1, for: "k")
        await until("1 sent and its pump ended") { !writer.hasActivePumps }
        #expect(sent == [1])
        #expect(slept.isEmpty)
        writer.submit(2, for: "k")
        await until("the new pump waits out the interval") { sleepGate.count == 1 }
        #expect(sent == [1])
        #expect(slept.first.map { $0 > .seconds(3500) && $0 <= .seconds(3600) } == true)
        // The release replaces 2 and goes out as soon as the remainder ends, with no further wait.
        writer.finish(3, for: "k")
        sleepGate.open()
        await until("idle") { !writer.hasActivePumps }
        #expect(sent == [1, 3])
        #expect(slept.count == 1)
        #expect(drained == [1, 3])
        // Another key keeps its own interval.
        writer.submit(9, for: "other")
        await until("9 sent") { !writer.hasActivePumps }
        #expect(sent == [1, 3, 9])
        #expect(slept.count == 1)
        sleepGate.openAll()
    }

    @Test func stopReportingStillSendsReleasedValuesAndDropsOpenOnes() async {
        let gate = TestGate()
        let writer = LatestWinsWriter<String, Int>(interval: .zero)
        var sent: [String] = []
        var drained = 0
        writer.send = { key, value, reporting in
            await gate.wait()
            sent.append("\(key) \(value) \(reporting ? "reported" : "unreported")")
            return .sent
        }
        writer.drained = { _, _ in drained += 1 }
        writer.submit(63, for: "released")
        writer.submit(10, for: "open")
        await until("both in flight") { gate.count == 2 }
        writer.finish(80, for: "released")
        writer.submit(20, for: "open")
        writer.stopReporting()
        gate.open()
        gate.open()
        await until("80 in flight") { gate.count == 1 }
        gate.open()
        await until("idle") { !writer.hasActivePumps }
        // The two keys' pumps reach the gate in either order; per key the order is fixed.
        #expect(sent.filter { $0.hasPrefix("released") } == ["released 63 reported", "released 80 unreported"])
        #expect(sent.filter { $0.hasPrefix("open") } == ["open 10 reported"])
        #expect(drained == 0)
        // A new gesture after the stop reports again.
        writer.submit(5, for: "open")
        await until("5 in flight") { gate.count == 1 }
        gate.open()
        await until("idle again") { !writer.hasActivePumps }
        #expect(sent.last == "open 5 reported")
        #expect(drained == 1)
    }

    @Test func stopReportingWaitsOutTheIntervalBeforeTheReleasedValue() async {
        let sleepGate = TestGate()
        let writer = LatestWinsWriter<String, Int>(interval: .seconds(3600)) { _ in await sleepGate.wait() }
        var sent: [Int] = []
        writer.send = { _, value, _ in
            sent.append(value)
            return .sent
        }
        writer.submit(1, for: "k")
        await until("1 sent") { sent == [1] }
        writer.submit(2, for: "k")
        await until("the interval sleep") { sleepGate.count == 1 }
        writer.finish(3, for: "k")
        writer.stopReporting()
        sleepGate.open()
        await until("idle") { !writer.hasActivePumps }
        #expect(sent == [1, 3])
        sleepGate.openAll()
    }

    @Test func anUnreportedFailureKeepsTheWaitingValue() async {
        let gate = TestGate()
        let writer = LatestWinsWriter<String, Int>(interval: .zero)
        var sent: [Int] = []
        var drained: [Int] = []
        writer.send = { _, value, _ in
            await gate.wait()
            sent.append(value)
            return value == 1 ? .failedUnreported : .sent
        }
        writer.drained = { _, value in drained.append(value) }
        writer.submit(1, for: "k")
        await until("1 in flight") { gate.count == 1 }
        writer.submit(2, for: "k")
        gate.open()
        await until("2 in flight") { gate.count == 1 }
        gate.open()
        await until("idle") { !writer.hasActivePumps }
        #expect(sent == [1, 2])
        #expect(drained == [2])
    }

    @Test func releaseSkipsOnlyAValueSentInTheSameGesture() async {
        let writer = LatestWinsWriter<String, Int>(interval: .zero)
        var sent: [Int] = []
        var drained: [Int] = []
        writer.send = { _, value, _ in
            sent.append(value)
            return .sent
        }
        writer.drained = { _, value in drained.append(value) }
        // Same gesture: 7 already went out, so its release sends nothing.
        writer.submit(7, for: "k")
        await until("7 sent") { !writer.hasActivePumps }
        writer.finish(7, for: "k")
        #expect(!writer.hasActivePumps)
        #expect(sent == [7])
        // A new gesture whose change and release land in one turn: the earlier 7 must not swallow it.
        writer.submit(7, for: "k")
        writer.finish(7, for: "k")
        await until("7 sent again") { !writer.hasActivePumps }
        #expect(sent == [7, 7])
        #expect(drained == [7, 7])
    }

    @Test func aCancelledPumpNeverReportsDrained() async {
        let writer = LatestWinsWriter<String, Int>(interval: .zero)
        let gate = TestGate()
        var returned = false
        var drained = 0
        writer.send = { _, _, _ in
            await gate.wait()
            returned = true
            return .sent
        }
        writer.drained = { _, _ in drained += 1 }
        writer.submit(1, for: "k")
        await until("1 in flight") { gate.count == 1 }
        writer.stopReporting()
        // The write in flight cannot be called back: the pump stays (one in flight per key) until it returns.
        #expect(writer.hasActivePumps)
        gate.open()
        await until("the send returned") { returned }
        await until("the pump ended") { !writer.hasActivePumps }
        #expect(drained == 0)
    }
}
