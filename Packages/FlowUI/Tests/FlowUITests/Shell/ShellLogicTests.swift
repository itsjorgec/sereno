// ShellLogicTests — the UIKit-free parts of the shell views: palette filtering and grouping (DESIGN §5 "Add"),
// section placeholders, System Settings deep links (#33).

import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Shell logic")
@MainActor
struct ShellLogicTests {
    @Test("the palette lists the 12 types grouped by category in the tray's category order")
    func paletteGroups() {
        let groups = ActionPaletteItems.grouped(ActionPaletteItems.matching(""))
        #expect(groups.map(\.category) == ActionCategory.allCases)
        #expect(groups.flatMap(\.types).count == 12)
        #expect(groups[0].types == [.deviceEvent, .schedule, .webhook])
    }

    @Test("the palette filters by label, raw value and description, case-insensitively")
    func paletteFilter() {
        #expect(ActionPaletteItems.matching("NOTI") == [.notify])
        #expect(ActionPaletteItems.matching("send_to") == [.sendToFlow])
        #expect(ActionPaletteItems.matching("sqlite") == [.store])
        #expect(ActionPaletteItems.matching("zzz").isEmpty)
    }

    @Test("section placeholders say the section arrives in wave 2")
    func placeholders() {
        for section in [AppSection.devices, .data, .credentials, .settings] {
            let placeholder = SectionPlaceholder(section: section)
            #expect(placeholder.title == section.label)
            #expect(placeholder.message == "\(section.label) arrives in wave 2.")
        }
    }

    @Test("System Settings deep links parse as URLs with the System Settings scheme")
    func deepLinks() throws {
        for link in [SystemSettingsLink.homeKitPrivacy] + SystemSettingsLink.energyChain {
            let url = try #require(URL(string: link))
            #expect(url.scheme == "x-apple.systempreferences")
        }
        #expect(SystemSettingsLink.homeKitPrivacy.hasSuffix("Privacy_HomeKit"))
        #expect(SystemSettingsLink.energy.hasSuffix("com.apple.Battery-Settings.extension"))
    }

    @Test("Energy link chain: Battery, then Energy Saver, then the Settings app; stops at the first that opens")
    @MainActor
    func energyFallbackOrder() async {
        #expect(SystemSettingsLink.energyChain == [
            SystemSettingsLink.energy, SystemSettingsLink.energySaver, SystemSettingsLink.settingsApp,
        ])
        var tried: [String] = []
        let opened = await SystemSettingsLink.firstOpened(SystemSettingsLink.energyChain) { url in
            tried.append(url.absoluteString)
            return url.absoluteString == SystemSettingsLink.energySaver
        }
        #expect(opened == SystemSettingsLink.energySaver)
        #expect(tried == [SystemSettingsLink.energy, SystemSettingsLink.energySaver])
        let none = await SystemSettingsLink.firstOpened(SystemSettingsLink.energyChain) { _ in false }
        #expect(none == nil)
    }
}
