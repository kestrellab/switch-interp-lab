import SwiftUI

/// "Play online with a friend", from the game page or the pause menu: what kind of match this game gets, then Game
/// Center's invite or automatic matching, and where the lobby has got to.
struct NetplaySheet: View {
    let game: Game
    let file: URL
    @Environment(\.dismiss) private var dismiss
    private var lobby: NetplayLobby { NetplayLobby.shared }

    private var mode: Netplay.Mode? { Netplay.mode(for: game, file: file) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let mode {
                        Label(modeText(mode), systemImage: mode == .rollback ? "arrow.uturn.backward.circle" : "timer")
                        if mode == .lockstep && game.system != .gamecube {
                            Label("Experimental for this console: it may fall out of step.", systemImage: "flask")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Label(Netplay.exclusionReason(for: game.system).localized, systemImage: "wifi.slash")
                    }
                } header: {
                    Text(game.title)
                } footer: {
                    Text("Both players need Kestrel Lab with the same build and exactly the same game file. The friend who invites hosts: their settings and, on the GameCube, their memory card saves are used for the match. The guest's own saves aren't changed. Cheats, rewind, fast-forward and loading save states are off during a match.")
                }

                if mode != nil {
                    Section {
                        Button {
                            lobby.begin(.invite, game: game, file: file)
                        } label: { Label("Invite a friend", systemImage: "person.badge.plus") }
                        Button {
                            lobby.begin(.automatch, game: game, file: file)
                        } label: { Label("Find a player with this game", systemImage: "person.2.wave.2") }
                    } footer: {
                        Text("Uses Game Center. Your friend gets the invite as a notification; there are no codes or servers to set up.")
                    }
                    .disabled(lobby.isActive && lobby.stage != .ready)
                }

                if lobby.stage != .idle {
                    Section("Status") {
                        NetplayStatusRow()
                        if lobby.isActive {
                            Button("Cancel", role: .destructive) { lobby.leave(.cancelled) }
                        }
                    }
                }

                // Kestrel Lab for Windows' own netplay, with a room code (PCNetplay).
                PCNetplaySection(game: game, file: file)
            }
            .labelStyle(.tealIcon)
            .navigationTitle("Play online")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        lobby.dismissEnded()
                        PCNetplay.shared.dismissEnded()
                        dismiss()
                    }
                }
            }
        }
        // Sheets can drop back to system blue after a trait change (e.g. a screenshot); keep the teal here.
        .tint(Theme.v)
    }

    private func modeText(_ mode: Netplay.Mode) -> String {
        switch mode {
        case .rollback: "Rollback netplay: your own buttons respond at once, even with some lag.".localized
        case .lockstep: "Delay-based netplay: both games wait for each other's buttons, a few frames later.".localized
        }
    }
}

/// Where the lobby has got to, in words.
struct NetplayStatusRow: View {
    private var lobby: NetplayLobby { NetplayLobby.shared }

    var body: some View {
        HStack(spacing: 10) {
            switch lobby.stage {
            case .ended(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message)
            case .ready, .playing:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(String(format: "Playing with %@".localized, lobby.friendName ?? "your friend".localized))
            default:
                ProgressView()
                Text(stageText)
            }
            Spacer(minLength: 0)
            if let trip = lobby.roundTrip {
                NetplayPing(seconds: trip)
            }
        }
        .font(.callout)
    }

    private var stageText: String {
        switch lobby.stage {
        case .signingIn: "Signing in to Game Center…".localized
        case .checkingGame: "Checking the game file…".localized
        case .findingPlayer: "Waiting for a player…".localized
        case .agreeing: "Comparing games and settings…".localized
        default: ""
        }
    }
}

/// The round trip in milliseconds, coloured by how playable it is.
struct NetplayPing: View {
    let seconds: Double

    var body: some View {
        let ms = Int((seconds * 1000).rounded())
        Label("\(ms) ms", systemImage: "wifi")
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(ms < 80 ? Color.green : ms < 160 ? Color.yellow : Color.red)
    }
}

/// The badge over a game during a match: the friend, the connection, the match's state, and the preset messages.
struct NetplayBadge: View {
    var onLeave: () -> Void
    @State private var showsMessages = false
    private var lobby: NetplayLobby { NetplayLobby.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "person.2.fill")
                Text(lobby.friendName ?? "Friend".localized).lineLimit(1)
                if let trip = lobby.roundTrip { NetplayPing(seconds: trip) }
                Text(stateText).foregroundStyle(.secondary)
                Menu {
                    ForEach(Netplay.quickMessages.indices, id: \.self) { index in
                        Button(Netplay.quickMessages[index].localized) { lobby.sendQuickMessage(index) }
                    }
                    Divider()
                    Button("Leave the match", role: .destructive, action: onLeave)
                } label: {
                    Image(systemName: "ellipsis.bubble")
                }
            }
            .font(.caption.weight(.semibold))
            if lobby.friendPaused {
                Text(String(format: "%@ paused the game".localized, lobby.friendName ?? "Your friend".localized))
                    .font(.caption)
            }
            if let message = lobby.friendMessage, Date().timeIntervalSince(message.at) < 5 {
                Text("\(lobby.friendName ?? "Friend".localized): \(message.text)")
                    .font(.caption.weight(.semibold))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var stateText: String {
        let report = lobby.engineStatus
        switch report.state {
        case .starting: return "Starting…".localized
        case .waiting: return "Waiting for friend".localized
        case .ended: return "Ended".localized
        case .running:
            if report.mode == .lockstep { return String(format: "%d-frame delay".localized, report.delay) }
            return report.rollbackFrames > 0 ? String(format: "Rollback %d".localized, report.rollbackFrames) : "Rollback".localized
        }
    }
}
