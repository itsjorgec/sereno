import FlowFormat
import Testing

@Suite("FlowFormat")
struct FlowFormatTests {
    @Test func formatConstants() {
        #expect(FlowFormat.formatIdentifier == "APP_NAME.flow")
        #expect(FlowFormat.formatVersion == 1)
    }
}
