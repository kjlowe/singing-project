import SwiftUI

struct DoReMiApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @StateObject private var coach = Coach()

    var body: some Scene {
        Window("Do-Re-Mi", id: "main") { ContentView(coach: coach) }
            .defaultSize(width: 1180, height: 620)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

// "--snapshot <folder>" draws pictures of the window for checking its looks, without using the microphone.
if let flag = CommandLine.arguments.firstIndex(of: "--snapshot"), flag + 1 < CommandLine.arguments.count {
    MainActor.assumeIsolated { Snapshot.run(folder: URL(fileURLWithPath: CommandLine.arguments[flag + 1])) }
} else {
    DoReMiApp.main()
}
