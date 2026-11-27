import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var app: AppModel
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Sound") {
                    Toggle("Announcer", isOn: $app.settings.announcer)
                    Toggle("Crowd and chimes", isOn: $app.settings.crowd)
                    Toggle("Confirm hits with the bat sound", isOn: $app.settings.useSoundForContact)
                    if !app.micReady {
                        Text("Microphone access is off, so hits are confirmed by camera only. Turn it on in iPhone Settings → MAG Batting Simulator.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Ballpark") {
                    TextField("Park name", text: $app.settings.parkName)
                    Picker("Time of day", selection: $app.settings.timeOfDay) {
                        ForEach(TimeOfDay.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text("Fences follow each player's USSSA age group (set in Players). \"Full size\" is a big-league park.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Team mode") {
                    Toggle("Rotate hitters automatically", isOn: $app.settings.teamMode)
                    Stepper("Swings per turn: \(app.settings.swingsPerTurn)", value: $app.settings.swingsPerTurn, in: 1...20)
                    Stepper("Home Run Derby outs: \(app.settings.derbyOuts)", value: $app.settings.derbyOuts, in: 3...15)
                }
                Section("Camera") {
                    LabeledContent("Tee distance",
                                   value: app.camera.teeDistanceInches.map { String(format: "%.1f ft (LiDAR)", $0 / 12) } ?? "From ball size")
                    Text("Re-run Setup on the Hit screen any time the tripod moves.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Data") {
                    LabeledContent("Saved hits", value: "\(app.hits.count)")
                    Button("Delete all hits, clips and badges", role: .destructive) { confirmDelete = true }
                }
                Section("Help") {
                    Button("Show the first-time guide") { app.settings.hasOnboarded = false }
                    Text("The Setup wizard (yellow button on the Hit screen) re-checks the tripod, light, tee and distance.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("About") {
                    Text("MAG Batting Simulator 1.0")
                    Text("Fence distances: USSSA National By-Laws, Chart 7.01.A-1 (edition Aug 1, 2025, rev. 3/25/2026).")
                    Text("Speeds and angles are estimates from one iPhone camera.")
                }
                .font(.footnote)
            }
            .navigationTitle("Settings")
            .confirmationDialog("Delete all hits, clips and badges? Players stay.", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { app.deleteAllData() }
            }
        }
    }
}
