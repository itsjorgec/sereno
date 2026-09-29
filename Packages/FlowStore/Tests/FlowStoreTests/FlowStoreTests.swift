import FlowStore
import Testing

@Suite("FlowStore")
struct FlowStoreTests {
    @Test func placeholder() {
        #expect(FlowStore.schemaVersion >= 0)
    }
}
