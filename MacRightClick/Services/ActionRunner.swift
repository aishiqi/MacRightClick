import AppKit

/// Runs scripts handed over by the Finder extension.
///
/// Any website or app can open a `macrightclick://` URL, so this accepts only
/// what the extension sends: a script the user saved, named by its random id.
/// Every other action runs inside the extension.
enum ActionRunner {
    static func run(_ url: URL) {
        guard let command = ActionCommand.from(url: url),
              command.kind == .runScript,
              let script = SharedConfig.load().scripts.first(where: { $0.id == command.id })
        else {
            NSLog("MacRightClick: ignored an unsupported URL")
            return
        }
        runScript(script, paths: command.paths)
    }

    private static func runScript(_ script: ScriptItem, paths: [String]) {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        let directory = PathResolver.targetDirectory(selected: urls, targeted: nil)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ScriptRunner.run(script, directory: directory, files: paths)
            if result.exitCode != 0 {
                DispatchQueue.main.async {
                    presentScriptFailure(name: script.name, result: result)
                }
            }
        }
    }

    private static func presentScriptFailure(name: String, result: ScriptRunner.Result) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "“\(name)” failed"
        // Keep the alert on screen: the end of each stream is the useful part.
        let limit = 1000
        let output = [result.stderr, result.stdout]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { $0.count > limit ? "…" + $0.suffix(limit) : $0 }
            .joined(separator: "\n\n")
        alert.informativeText = output.isEmpty ? "Exit code \(result.exitCode)." : output
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

}

