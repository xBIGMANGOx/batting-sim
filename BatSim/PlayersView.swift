import SwiftUI
import PhotosUI

/// Kid profiles: name, avatar, bats, age group (USSSA fences).
struct PlayersView: View {
    @EnvironmentObject var app: AppModel
    @State private var editing: Player?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14)], spacing: 14) {
                    ForEach(app.players) { p in
                        Button { app.select(p) } label: { card(p) }
                            .contextMenu {
                                Button("Edit") { editing = p }
                                Button("Delete", role: .destructive) { app.deletePlayer(p) }
                            }
                    }
                    Button {
                        editing = Player(name: "", colorIndex: app.players.count)
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "plus.circle.fill").font(.system(size: 44))
                            Text("Add player").font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 150)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                    }
                }
                .padding()
                Text("Tap a player to make them the batter. Press and hold to edit.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Who's up?")
            .sheet(item: $editing) { p in PlayerEditor(player: p) }
        }
    }

    private func card(_ p: Player) -> some View {
        VStack(spacing: 6) {
            PlayerAvatar(player: p, size: 70)
            Text(p.name).font(.system(size: 22, weight: .heavy))
            Text("\(p.bats.rawValue) · \(p.division.rawValue)").font(.subheadline)
            HStack(spacing: 10) {
                Label("\(Int(p.bestSpeedMPH.rounded())) mph", systemImage: "bolt.fill")
                Label("\(p.badges.count)", systemImage: "rosette")
            }
            .font(.caption)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(.vertical, 8)
        .background(p.color.opacity(app.currentPlayerID == p.id ? 0.9 : 0.35), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(app.currentPlayerID == p.id ? Color.yellow : Color.clear, lineWidth: 4))
    }
}

struct PlayerAvatar: View {
    let player: Player
    var size: CGFloat = 44
    var body: some View {
        if let d = player.photo, let ui = UIImage(data: d) {
            Image(uiImage: ui).resizable().scaledToFill()
                .frame(width: size, height: size).clipShape(Circle())
        } else {
            Text(player.emoji).font(.system(size: size * 0.8))
                .frame(width: size, height: size)
        }
    }
}

struct PlayerEditor: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var player: Player
    @State private var hasBirthday = false
    @State private var autoDivision = true
    @State private var photoItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $player.name)
                        .font(.title2)
                }
                Section("Avatar") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8)) {
                        ForEach(Palette.emojis, id: \.self) { e in
                            Text(e).font(.system(size: 30))
                                .padding(4)
                                .background(player.emoji == e ? Color.yellow.opacity(0.4) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 8))
                                .onTapGesture { player.emoji = e }
                        }
                    }
                    HStack {
                        ForEach(0..<Palette.colors.count, id: \.self) { i in
                            Circle().fill(Palette.colors[i]).frame(width: 28, height: 28)
                                .overlay(Circle().stroke(Color.white, lineWidth: player.colorIndex == i ? 3 : 0))
                                .onTapGesture { player.colorIndex = i }
                        }
                    }
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(player.photo == nil ? "Use a photo instead" : "Change photo", systemImage: "photo")
                    }
                    if player.photo != nil {
                        Button("Remove photo", role: .destructive) { player.photo = nil }
                    }
                }
                Section("Bats") {
                    Picker("Bats", selection: $player.bats) {
                        ForEach(Bats.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Toggle("Birthday", isOn: $hasBirthday)
                    if hasBirthday {
                        DatePicker("Born", selection: Binding(get: { player.birthDate ?? Date() },
                                                              set: { player.birthDate = $0 }),
                                   displayedComponents: .date)
                    }
                    Toggle("Pick age group from birthday", isOn: $autoDivision)
                        .disabled(!hasBirthday)
                    if !autoDivision || !hasBirthday {
                        Picker("Age group", selection: Binding(get: { player.divisionOverride ?? .u6 },
                                                               set: { player.divisionOverride = $0 })) {
                            ForEach(Division.allCases) { Text($0.rawValue).tag($0) }
                        }
                    }
                    Text("Fences: \(Int(effectiveDivision.fenceLinesFt)) ft down the lines, \(Int(effectiveDivision.fenceCenterFt)) ft to center (USSSA \(effectiveDivision.rawValue)).")
                        .font(.footnote).foregroundStyle(.secondary)
                } header: {
                    Text("Age group")
                } footer: {
                    Text("Auto uses age on April 30 of the season. Check your league's rule and override if needed.")
                }
            }
            .navigationTitle(player.name.isEmpty ? "New player" : player.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var p = player
                        if !hasBirthday { p.birthDate = nil }
                        if hasBirthday && autoDivision { p.divisionOverride = nil }
                        else if p.divisionOverride == nil { p.divisionOverride = .u6 }
                        app.savePlayer(p)
                        dismiss()
                    }
                    .disabled(player.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                hasBirthday = player.birthDate != nil
                autoDivision = player.divisionOverride == nil
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let ui = UIImage(data: data) {
                        player.photo = ui.resizedSquare(240).jpegData(compressionQuality: 0.8)
                    }
                }
            }
        }
    }

    private var effectiveDivision: Division {
        var p = player
        if !hasBirthday { p.birthDate = nil }
        if hasBirthday && autoDivision { p.divisionOverride = nil }
        return p.division
    }
}

extension UIImage {
    func resizedSquare(_ side: CGFloat) -> UIImage {
        let s = min(size.width, size.height)
        let crop = CGRect(x: (size.width - s) / 2, y: (size.height - s) / 2, width: s, height: s)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            let scale = side / s
            draw(in: CGRect(x: -crop.minX * scale, y: -crop.minY * scale,
                            width: size.width * scale, height: size.height * scale))
        }
    }
}
