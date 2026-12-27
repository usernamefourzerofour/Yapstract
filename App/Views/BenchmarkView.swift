import SwiftUI

/// A tool for development: finds out how many episodes this phone should work on at the same time.
struct BenchmarkView: View {
    @State private var benchmark = Benchmark.shared
    @State private var power = Power.shared
    @State private var languages: [String] = []
    @State private var language = ""

    var body: some View {
        Form {
            Section {
                if benchmark.isRunning {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(benchmark.step ?? "")
                    }
                    Button("Stop", role: .destructive) { benchmark.stop() }
                } else {
                    Picker("Language", selection: $language) {
                        ForEach(languages, id: \.self) { Text(Locale.current.localizedString(forLanguageCode: $0) ?? $0).tag($0) }
                    }
                    Button("Start") { benchmark.start(in: language) }.disabled(language.isEmpty)
                }
            } footer: {
                Text("Transcribes four minutes of an episode in this language, and summarises part of a transcript, with 1 to 4 at once. Without a downloaded episode, it downloads one and removes it again. Keep Yapstract open. Other work waits meanwhile.")
            }
            .listRowBackground(Theme.bubble)
            if !power.isCharging || power.isLow {
                Section {
                    Label(power.isLow ? "Turn off Low Power Mode for a fair result." : "Connect the charger to measure what happens at night.",
                          systemImage: "powerplug")
                }
                .listRowBackground(Theme.bubble)
            }
            if let problem = benchmark.problem {
                Section("Problem") { Text(problem) }.listRowBackground(Theme.bubble)
            }
            results("Transcribing", .speech)
            results("Summarising", .summary)
            results("Together", .both)
            if !benchmark.rows.isEmpty, !benchmark.isRunning {
                Section { ShareLink("Share the results", item: benchmark.report) } footer: { Text(benchmark.conditions) }
                    .listRowBackground(Theme.bubble)
            }
        }
        .page()
        .onAppear {
            languages = benchmark.languages
            // Danish uses another speech engine than English.
            if language.isEmpty { language = languages.contains("da") ? "da" : languages.first ?? "" }
        }
        .navigationTitle("Benchmark")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func results(_ title: String, _ kind: Benchmark.Row.Kind) -> some View {
        let rows = benchmark.rows.filter { $0.kind == kind }
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(.yap(.body, .bold))
                        Text(row.speed)
                        Text(row.result.seconds.formatted(.number.precision(.fractionLength(1))) + " s, heat: \(row.heat)"
                             + (row.result.failed > 0 ? ", \(row.result.failed) failed" : ""))
                            .font(.yap(.footnote)).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(title)
            } footer: {
                if let best = benchmark.best(kind) { Text("Best: \(best) at once") }
            }
            .listRowBackground(Theme.bubble)
        }
    }
}
