import FlowFormat
import Foundation
import Testing

@Suite("FlowFormat")
struct FlowFormatTests {
    @Test func formatConstants() {
        #expect(FlowFormat.formatIdentifier == "APP_NAME.flow")
        #expect(FlowFormat.formatVersion == 1)
    }

    @Test func schemaIsBundledAndReadable() throws {
        #expect(FlowFormat.schemaURL.lastPathComponent == "flow.v1.schema.json")
        let data = try FlowFormat.schemaData()
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("\"$id\": \"https://github.com/APP_NAME/flow.v1.schema.json\""))
        #expect(text.contains("\"additionalProperties\": false"))
    }
}
