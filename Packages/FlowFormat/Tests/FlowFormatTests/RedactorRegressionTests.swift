// Regression tests proposed by the review of 8909c9a (to be merged into SecretRedactorTests).
import FlowFormat
import Foundation
import Testing

@Suite("SecretRedactorRegressions", .timeLimit(.minutes(1)))
struct SecretRedactorRegressionTests {
    let mask = SecretRedactor.mask

    @Test(arguments: ["漢", "カ", "か", "ก", "한", "²", "½", "①"])
    func authSchemeAfterNonASCIIIsMasked(prefix: String) {
        #expect(SecretRedactor.redact("\(prefix)Bearer abcdef") == "\(prefix)Bearer \(mask)")
        #expect(SecretRedactor.redact("\(prefix)Basic dXNlcjpwYXNz") == "\(prefix)Basic \(mask)")
        #expect(SecretRedactor.redact("\(prefix)Token abcdefghijkl") == "\(prefix)Token \(mask)")
    }

    @Test func shortKeysWithoutStopsAreLinear() {
        for unit in ["a=", "x:", "s://", "ab/c="] {
            let text = String(repeating: unit, count: 100_000 / unit.count) // 100 KB, no whitespace or stop
            let start = ContinuousClock.now
            #expect(SecretRedactor.redact(text) == text)
            #expect(ContinuousClock.now - start < PerfBudget.scaled(.seconds(1)), "\(unit)")
        }
    }
}
