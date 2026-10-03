import FlowEngine
import FlowServices
@testable import FlowUI
import Testing

@Suite("Test result input captions")
struct TestResultFormattingTests {
    private func note(_ source: ActionTestResult.InputSource) -> String? {
        TestResultPresentation(ActionTestResult(
            output: [:], port: nil, error: nil, durationMilliseconds: 1, inputUsed: .null, inputSource: source
        )).inputNote
    }

    @Test("every input source has its caption")
    func captions() {
        #expect(note(.provided) == "Input: provided")
        #expect(note(.lastRun(RunID())) == "Input: last real run")
        #expect(note(.lastRunSynthetic(RunID())) == "Input: Run now event (synthetic)")
        #expect(note(.liveSample) == "Input: live sample (no run recorded)")
        #expect(note(.declaredShape) == "Input: declared shape (no run recorded)")
    }
}
