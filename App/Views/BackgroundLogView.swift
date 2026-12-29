import SwiftUI

struct BackgroundLogView: View {
    @State private var log = BackgroundLog.shared

    var body: some View {
        Form {
            Section {
                LabeledContent("Background App Refresh", value: UIApplication.shared.backgroundRefreshStatus == .available ? "On" : "Off")
            } footer: {
                Text("iOS decides when Yapstract may work in the background, mostly at night while the iPhone charges and is not used. It never may when Background App Refresh is off in iOS Settings, or after you have swiped the app away in the app switcher, until you open it again.")
            }
            .listRowBackground(Theme.bubble)
            Section("Latest") {
                if log.entries.isEmpty { Text("Nothing yet").foregroundStyle(.secondary) }
                ForEach(log.entries) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.text)
                        Text(entry.date, format: .dateTime.weekday().day().month().hour().minute()).font(.yap(.footnote)).foregroundStyle(.secondary)
                    }
                }
            }
            .listRowBackground(Theme.bubble)
        }
        .page()
        .navigationTitle("Background work")
        .navigationBarTitleDisplayMode(.inline)
    }
}
