import Foundation
import PackagePlugin

/// Gives EngineChecks its `checkLists`, written by CheckListGen from the target's own files on every build that
/// adds, removes or changes one.
@main
struct CheckListPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        guard let target = target as? SourceModuleTarget else { return [] }
        let files = target.sourceFiles(withSuffix: "swift").map(\.url).sorted { $0.path < $1.path }
        let output = context.pluginWorkDirectoryURL.appending(path: "CheckLists.swift")
        return [.buildCommand(
            displayName: "Listing \(target.name)'s checks types",
            executable: try context.tool(named: "CheckListGen").url,
            arguments: [output.path] + files.map(\.path),
            inputFiles: files,
            outputFiles: [output]
        )]
    }
}
