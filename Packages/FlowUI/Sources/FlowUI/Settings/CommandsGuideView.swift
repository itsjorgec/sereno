// CommandsGuideView — "How to write a script" (D-163) in place of the pane's content, in the D-147 look: "‹ Commands",
// the title, a preface, numbered steps with copyable blocks, closing notes. The words follow
// `docs/guides/run-command.md` (the full reference); this is its short form for the pane.

import SwiftUI

enum CommandsGuideText {
    static let title = "Write a script for Run Command"
    static let preface = "A Run Command step runs one script file you put in Sereno's scripts folder and approved. "
        + "A Flow holds only the file's name and parameter values, never a path or a command line. Sereno can read "
        + "and run the folder's files but can't write there, so only you can add or change a script."

    static let wrapperExample = """
    #!/bin/zsh
    # sereno: name = Ookla speed test
    # sereno: description = Measures download, upload and ping with Ookla's CLI
    # sereno: output = json
    # sereno: timeout = 120
    # sereno: param server_id = integer, optional, min 1, flag --server-id=
    # sereno: help server_id = An Ookla server number. Leave empty for the nearest server.
    exec /opt/homebrew/bin/speedtest --format=json --accept-license --accept-gdpr "$@"
    """

    static let steps: [String] = [
        "Name the file with lowercase letters, digits and _, starting with a letter, and no extension. "
            + "The name is what Flows use, for example ookla_speedtest.",
        "Keep it a small wrapper: line 1 is #! and the interpreter's full path, then # sereno: lines that describe "
            + "it, then one line that runs the real program by its full path and passes \"$@\".",
        "Use full paths everywhere. The script gets a short PATH without Homebrew, so speedtest alone fails; "
            + "/opt/homebrew/bin/speedtest works. Find a path with which speedtest in Terminal.",
        "Make it executable with chmod +x, then come back here and approve it after reading the whole file.",
    ]

    static let headerKeys = "Header keys: name (required), description, output (json, text or none; text by "
        + "default), timeout (seconds, 120 by default, at most 3600), param <id> = <type> with options, and help "
        + "<id> = <text>. Types: string, integer, number, boolean, enum(a|b)."

    static let closing: [String] = [
        "Sereno never passes a credential to a script. A script that needs a token reads it itself, for example "
            + "with the security tool or its own config file.",
        "Approval pins this file, not the program it starts: an upgrade of /opt/homebrew/bin/speedtest changes what "
            + "the script does and Sereno can't tell. If the file changes by one byte, runs stop until you approve "
            + "it again.",
        "A script runs as you, outside Sereno's sandbox, so it can do anything you can. Approve only what you read.",
    ]
}

struct CommandsGuideView: View {
    /// The scripts folder, for the chmod example; `nil` without the bridge.
    let folder: String?
    let onBack: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                TextButton("‹ " + CommandsText.title, density: .dense, action: onBack)
                Text(CommandsGuideText.title)
                    .font(DesignTokens.Typography.flowTitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                paragraph(CommandsGuideText.preface, color: DesignTokens.Colors.textPrimary)
                ForEach(Array(CommandsGuideText.steps.enumerated()), id: \.offset) { index, text in
                    CommandsNumberedStep(number: index + 1, text: text) {
                        if index == 1 {
                            CommandCodeBlock(text: CommandsGuideText.wrapperExample, copyLabel: "Copy example") {
                                CopyJSON.copyToPasteboard(CommandsGuideText.wrapperExample)
                            }
                        } else if index == 3, let folder {
                            let command = CommandsText.chmodCommand(path: folder + "/ookla_speedtest")
                            CommandCodeBlock(text: command, copyLabel: "Copy") {
                                CopyJSON.copyToPasteboard(command)
                            }
                        }
                    }
                }
                paragraph(CommandsGuideText.headerKeys, color: DesignTokens.Colors.textPrimary)
                ForEach(CommandsGuideText.closing, id: \.self) { text in
                    paragraph(text, color: DesignTokens.Colors.textSecondary)
                }
            }
            .padding(DesignTokens.Spacing.sp6)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DesignTokens.Colors.surface)
    }

    private func paragraph(_ text: String, color: Color) -> some View {
        Text(text)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview("How to write a script") {
    CommandsGuideView(folder: "/Users/someone/Library/Application Scripts/com.example.sereno", onBack: {})
        .frame(width: 640, height: 720)
}
