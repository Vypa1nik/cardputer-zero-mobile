import SwiftUI

enum AppInfo {
    static var name: String {
        let bundle = Bundle.main
        return bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? ProcessInfo.processInfo.processName
    }
}

struct AboutView: View {
    var body: some View {
        Form {
            Section {
                Text(AppInfo.name).font(.title2.bold())
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    LabeledContent("about.version", value: version)
                }
                LabeledContent("about.author", value: String(localized: "about.credit"))
                Text("about.independent").foregroundStyle(.secondary)
            }
            Section("about.help") {
                Label("about.darkTime", systemImage: "moon")
                Label("about.privacy", systemImage: "lock")
            }
            Section("about.credits") {
                Text("about.zerodesk")
                Text("about.swiftTerm")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("about.title")
        .navigationBarTitleDisplayMode(.inline)
    }
}
