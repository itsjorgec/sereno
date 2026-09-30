// JSONPretty — deterministic pretty-printer (sorted keys, 2-space indent) used by raw mode and Copy JSON.

import FlowEngine
import Foundation

public enum JSONPretty {
    public static func string(_ value: JSONValue, indent: Int = 2) -> String {
        var out = ""
        write(value, level: 0, indent: indent, into: &out)
        return out
    }

    private static func write(_ value: JSONValue, level: Int, indent: Int, into out: inout String) {
        switch value {
        case let .array(elements):
            guard !elements.isEmpty else { out += "[]"
                return
            }
            let pad = String(repeating: " ", count: (level + 1) * indent)
            out += "[\n"
            for (offset, element) in elements.enumerated() {
                out += pad
                write(element, level: level + 1, indent: indent, into: &out)
                out += offset == elements.count - 1 ? "\n" : ",\n"
            }
            out += String(repeating: " ", count: level * indent) + "]"
        case let .object(members):
            guard !members.isEmpty else { out += "{}"
                return
            }
            let pad = String(repeating: " ", count: (level + 1) * indent)
            let keys = members.keys.sorted()
            out += "{\n"
            for (offset, key) in keys.enumerated() {
                out += pad + JSONValue.string(key).description + ": "
                write(members[key] ?? .null, level: level + 1, indent: indent, into: &out)
                out += offset == keys.count - 1 ? "\n" : ",\n"
            }
            out += String(repeating: " ", count: level * indent) + "}"
        case .null, .bool, .number, .string:
            out += value.description
        }
    }
}
