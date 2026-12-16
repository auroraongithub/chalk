import AppIntents

struct ChalkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RecordClassIntent(),
                    phrases: ["Record a class in \(.applicationName)", "Start recording in \(.applicationName)"],
                    shortTitle: "Record Class",
                    systemImageName: "record.circle")
    }
}
