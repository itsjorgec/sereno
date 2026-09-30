// v003_credential_metadata — the metadata the Credentials view shows beside each name (ADR 0026 §5,
// DESIGN §10 "Credentials").
//
// Every statement is additive, so a v001 or v002 database migrates in place and keeps its rows. The secret
// itself is still only in the Keychain (PRD §5.5, ADR 0019); these columns describe it.
import GRDB

/// SQL statements of migration `v003_credential_metadata`, one per element (ADR 0026 §5, PRD §9.2).
enum V003CredentialMetadata {
    /// The statement text applied, in order, by ``SchemaMigrator/migrator``.
    ///
    /// - `kind` — `api_key`, `bearer`, `basic` or `custom` (DESIGN §10); rows written before v003 are `custom`.
    /// - `created_at`, `last_used_at` — ``StoreTimestamp`` text; `NULL` for a row that predates the column or
    ///   a credential never read.
    /// - `note` — free text the user keeps about the credential; never the secret.
    static let statements: [String] = [
        "ALTER TABLE credentials ADD COLUMN kind TEXT NOT NULL DEFAULT 'custom'",
        "ALTER TABLE credentials ADD COLUMN created_at TEXT",
        "ALTER TABLE credentials ADD COLUMN last_used_at TEXT",
        "ALTER TABLE credentials ADD COLUMN note TEXT",
    ]
}
