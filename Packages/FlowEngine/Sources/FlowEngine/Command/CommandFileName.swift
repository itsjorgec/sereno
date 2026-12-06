// CommandFileName — which entries of the scripts folder are commands (ADR 0042 §4 "One command = one file", D-164).

/// The slug rule for a command file and the reason a folder entry is not a command (ADR 0042 §4). The file name is
/// the slug a Flow stores: `[a-z][a-z0-9_]{0,47}`, no extension. Names starting with `.` are skipped silently.
public enum CommandFileName {
    /// The longest slug, in characters.
    public static let maxLength = 48

    /// What one folder entry is, judged by its name and file kind (ADR 0042 §4 check 1).
    public enum Classification: Sendable, Hashable {
        /// A regular file whose name is a valid slug: a command, whatever its contents.
        case command
        /// A name starting with `.` (`.DS_Store`): not listed anywhere.
        case hidden
        /// Listed under "Other files" with the reason (D-164).
        case other(OtherScriptFileReason)
    }

    /// Whether `name` matches `[a-z][a-z0-9_]{0,47}`.
    public static func isValidSlug(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, ("a" ... "z").contains(first),
              name.unicodeScalars.count <= maxLength else { return false }
        return name.unicodeScalars.allSatisfy { ("a" ... "z").contains($0) || ("0" ... "9").contains($0) || $0 == "_" }
    }

    /// Classifies an entry by its name and kind. The kind wins over the name: a link named `hello` is a link.
    public static func classify(name: String, kind: ScriptFile.Kind) -> Classification {
        if name.hasPrefix(".") || name.isEmpty {
            return .hidden
        }
        switch kind {
        case .symbolicLink: return .other(.link)
        case .directory: return .other(.directory)
        case .other: return .other(.notRegularFile)
        case .regular: break
        }
        if isValidSlug(name) {
            return .command
        }
        if let dot = name.firstIndex(of: ".") {
            let stem = String(name[..<dot])
            return .other(.hasExtension(suggestedName: isValidSlug(stem) ? stem : nil))
        }
        if name.unicodeScalars.count > maxLength, isValidSlug(String(name.prefix(maxLength))) {
            return .other(.tooLong)
        }
        return .other(.invalidCharacters)
    }
}

/// Why a folder entry is listed under "Other files" rather than as a command (D-164).
public enum OtherScriptFileReason: Sendable, Hashable {
    /// `speedtest.sh`; `suggestedName` is the part before the first `.` when that is a valid slug.
    case hasExtension(suggestedName: String?)
    /// `My-Script`, `9lives`.
    case invalidCharacters
    /// A valid-looking name over 48 characters.
    case tooLong
    /// A symbolic link, refused even when its target is fine (ADR 0042 §4 check 1).
    case link
    /// A folder.
    case directory
    /// A socket, FIFO or device file.
    case notRegularFile

    /// The D-164 reason text shown after the file name.
    public var message: String {
        switch self {
        case let .hasExtension(suggested?): "Names can't have an extension. Rename it to \(suggested)."
        case .hasExtension(nil): "Names can't have an extension."
        case .invalidCharacters: "Use lowercase letters, digits and _ only, starting with a letter."
        case .tooLong: "Names can be at most \(CommandFileName.maxLength) characters."
        case .link: "A link. Put a small script here instead."
        case .directory: "A folder."
        case .notRegularFile: "Not a regular file."
        }
    }
}
