import Foundation

/// The name Sereno shows for a HomeKit characteristic it could not map to a `Capability` (D-71). Pure, so it is
/// tested without HomeKit; `HomeKitAdapter` feeds it `HMCharacteristic.localizedDescription` and
/// `HMCharacteristic.metadata?.manufacturerDescription`.
public enum HomeKitCharacteristicNaming {
    /// HomeKit's localized description when it is a real name, else the accessory's manufacturer description,
    /// else `nil` (the UI then falls back to `Capability.displayName`). Each candidate is trimmed; an empty one,
    /// or one that is only a UUID (what HomeKit may echo for a type it does not know), does not count.
    public static func name(localizedDescription: String?, manufacturerDescription: String?) -> String? {
        usable(localizedDescription) ?? usable(manufacturerDescription)
    }

    private static func usable(_ candidate: String?) -> String? {
        guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty,
              UUID(uuidString: trimmed) == nil
        else {
            return nil
        }
        return trimmed
    }
}
