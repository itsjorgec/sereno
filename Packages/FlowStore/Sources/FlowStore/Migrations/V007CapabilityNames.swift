// v007_capability_names — HomeKit's own names for a device's unmapped characteristics (D-71).
//
// One additive statement, so a database written by a v006 build migrates in place:
//
// - `devices_cache.capability_names` — a JSON object from capability slug (`custom(<UUID>)`) to the name the
//   accessory gives that characteristic (`HMCharacteristic.localizedDescription`, or the metadata's
//   manufacturer description). Existing rows default to `{}`: no names until the recorder next sees the device.
//   Kept for removed devices so the exclusion picker's "Seen in the device log" rows still read by name.
import GRDB

/// SQL statements of migration `v007_capability_names` (D-71).
enum V007CapabilityNames {
    /// The statement text applied, in order, by ``SchemaMigrator/migrator``.
    static let statements: [String] = [
        """
        ALTER TABLE devices_cache ADD COLUMN capability_names TEXT NOT NULL DEFAULT '{}' \
        CHECK (json_valid(capability_names))
        """,
    ]
}
