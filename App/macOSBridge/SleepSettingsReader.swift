// SleepSettingsReader.swift — the active power source's idle-sleep setting (ADR 0028 §5, D-61).
//
// `IOPMCopyActivePMPreferences` is exported by IOKit.framework (it is in the SDK's IOKit.tbd and in Apple's open
// source IOPMLibPrivate.h) but not declared in the public SDK headers, so it is looked up with `dlsym` and every
// failure degrades to `nil`: the host then shows the 7c banner. It asks powerd for the preferences currently in
// force, keyed `"AC Power"` / `"Battery Power"` / `"UPS Power"`, each holding `"System Sleep Timer"` in minutes
// (`0` = never). `SleepDisabled` (`pmset disablesleep`) is read from the public IOPMrootDomain registry entry.
// `IOPSGetProvidingPowerSourceType` (public, IOPowerSources.h) names the active source. Read-only; never blocks
// on anything but powerd's reply, never logs a value.

import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import os

@MainActor
enum SleepSettingsReader {
    private static let logger = Logger(subsystem: "sereno.macosbridge", category: "power")

    private typealias CopyActivePMPreferences = @convention(c) () -> Unmanaged<CFDictionary>?

    private static let copyActivePMPreferences: CopyActivePMPreferences? = {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY | RTLD_NOLOAD),
              let symbol = dlsym(handle, "IOPMCopyActivePMPreferences")
        else {
            logger.notice("IOPMCopyActivePMPreferences unavailable; sleep settings unread")
            return nil
        }
        return unsafeBitCast(symbol, to: CopyActivePMPreferences.self)
    }()

    /// `["source": "ac"|"battery"|"ups"|"unknown", "sleepMinutes": Int, "sleepDisabled": Bool]` for the active
    /// source, or `nil` when IOKit has no answer.
    static func read() -> [String: Any]? {
        guard let copy = copyActivePMPreferences,
              let preferences = copy()?.takeRetainedValue() as? [String: Any]
        else { return nil }
        let source = activeSource()
        let key = switch source {
        case "battery": kIOPMBatteryPowerKey
        case "ups": kIOPMUPSPowerKey
        default: kIOPMACPowerKey
        }
        guard let settings = preferences[key] as? [String: Any],
              let minutes = (settings["System Sleep Timer"] as? NSNumber)?.intValue
        else { return nil }
        let disabled = (settings["SleepDisabled"] as? NSNumber)?.boolValue ?? false
        return [
            "source": source,
            "sleepMinutes": max(0, minutes),
            "sleepDisabled": disabled || rootDomainSleepDisabled(),
        ]
    }

    /// `IOPSGetProvidingPowerSourceType`: `"AC Power"` (desktops too), `"Battery Power"`, `"UPS Power"`.
    private static func activeSource() -> String {
        let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        guard let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else {
            return "unknown"
        }
        switch type {
        case kIOPMACPowerKey: return "ac"
        case kIOPMBatteryPowerKey: return "battery"
        case kIOPMUPSPowerKey: return "ups"
        default: return "unknown"
        }
    }

    /// `pmset disablesleep 1` shows as `SleepDisabled = Yes` on IOPMrootDomain.
    private static func rootDomainSleepDisabled() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "SleepDisabled" as CFString, kCFAllocatorDefault, 0)
        return (value?.takeRetainedValue() as? NSNumber)?.boolValue ?? false
    }
}
