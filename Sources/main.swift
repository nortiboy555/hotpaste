import Cocoa
import ServiceManagement

let arguments = CommandLine.arguments

func argument(after flag: String) -> String? {
    guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
    return arguments[i + 1]
}

let defaultConfigURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/HotPaste/snippets.json")
let configURL = argument(after: "--config").map { URL(fileURLWithPath: $0) } ?? defaultConfigURL

// Scriptable login item: HotPaste --login-item on|off (same as the menu checkbox).
if let mode = argument(after: "--login-item") {
    let service = SMAppService.mainApp
    do {
        switch mode {
        case "on": try service.register()
        case "off": try service.unregister()
        default: break
        }
        let names: [SMAppService.Status: String] = [.enabled: "enabled", .notRegistered: "off",
                                                    .requiresApproval: "requires approval in System Settings", .notFound: "not found"]
        print("login item: \(names[service.status] ?? "unknown")")
        exit(0)
    } catch {
        print("login item error: \(error.localizedDescription)")
        exit(1)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

// NSApplication.delegate is weak: keep the delegate alive for the whole run.
let delegate: NSApplicationDelegate
if arguments.contains("--selftest") {
    delegate = SelfTest(.local)
} else if arguments.contains("--selftest-settings") {
    delegate = SelfTest(.settings)
} else {
    delegate = AppDelegate(configURL: configURL)
}
app.delegate = delegate
app.run()
