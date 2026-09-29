import FlowUI
import Testing

@Suite("FlowUI")
struct FlowUITests {
    @Test func moduleName() {
        #expect(FlowUI.moduleName == "FlowUI")
    }
}
