import DeviceKit
import FlowFormat
import FlowStore
import Testing

/// FlowStore and FlowFormat keep frozen string copies of what ADR 0034 moved and added, because neither depends on
/// DeviceKit. This package sees all three, so it checks the copies agree with DeviceKit's tables.
@Suite("Capability set v2 copies agree with DeviceKit (ADR 0034 §7, §8)")
struct LegacyAliasParityTests {
    @Test("FlowStore's migration aliases are DeviceKit's Capability.legacyCustom")
    func migrationAliases() {
        let deviceKit = Capability.legacyCustom.mapValues { alias in
            LegacyCapabilityRewriteAlias(
                slug: alias.capability.stringValue,
                types: alias.deviceTypes.map { Set($0.map(\.rawValue)) }
            )
        }
        let store = LegacyCapabilityRewrite.aliases.mapValues { alias in
            LegacyCapabilityRewriteAlias(slug: alias.slug, types: alias.deviceTypes)
        }
        #expect(store == deviceKit)
    }

    @Test("FlowFormat's capability set v2 slugs are the 29 standard capabilities after the first twenty")
    func exportSlugs() {
        let added = Capability.standard.dropFirst(20).map(\.stringValue)
        #expect(added.count == 29)
        #expect(FlowFormat.capabilitySetV2Slugs == Set(added))
    }
}

private struct LegacyCapabilityRewriteAlias: Hashable {
    let slug: String
    let types: Set<String>?
}
