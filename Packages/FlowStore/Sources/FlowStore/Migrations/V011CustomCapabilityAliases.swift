// v011_custom_capability_aliases — the owner's names for vendor characteristics (ADR 0037 §5).
//
// One additive statement, so a v010 database migrates in place. `capability_aliases` holds one row per
// characteristic type UUID (upper-cased), never per device. Nothing stored elsewhere is rewritten: slugs
// keep saying `custom(<UUID>)` (ADR 0037 §4). An engine table (no `user_` prefix), so the query guard refuses it.
// `list_values` is a JSON object, raw value to label, in display order. `writable` defaults to 0: a write
// reaches a real accessory only after the owner turns it on (ADR 0037 §3).
import GRDB

/// SQL statements of migration `v011_custom_capability_aliases` (ADR 0037 §5).
enum V011CustomCapabilityAliases {
    /// The statement text applied, in order, by ``SchemaMigrator/migrator``.
    static let statements: [String] = [
        """
        CREATE TABLE capability_aliases (
            characteristic TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            unit TEXT,
            kind TEXT NOT NULL CHECK (kind IN ('toggle', 'number', 'text', 'list')),
            number_min REAL,
            number_max REAL,
            number_step REAL,
            list_values TEXT CHECK (list_values IS NULL OR json_valid(list_values)),
            treat_as TEXT,
            writable INTEGER NOT NULL DEFAULT 0 CHECK (writable IN (0, 1)),
            hidden INTEGER NOT NULL DEFAULT 0 CHECK (hidden IN (0, 1)),
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        )
        """,
    ]
}
