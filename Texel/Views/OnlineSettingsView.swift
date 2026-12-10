import SwiftUI

/// Settings › Online: which consoles play online, the community servers they use and the names other players see
/// (`OnlinePlay`). A game's own settings can turn it on or off for that game alone (`OnlineGameRow`).
struct OnlineSettingsView: View {
    @AppStorage(OnlinePlay.noticeKey) private var noticeAccepted = false
    @AppStorage(OnlinePlay.storageKey(.dreamcast, "all")) private var dreamcastAll = false
    @AppStorage(OnlinePlay.storageKey(.dreamcast, "bba")) private var dreamcastBBA = false
    @AppStorage(OnlinePlay.storageKey(.psp, "all")) private var pspAll = false
    @AppStorage(OnlinePlay.storageKey(.psp, "server")) private var pspServer = ""
    @AppStorage(OnlinePlay.storageKey(.psp, "customServer")) private var pspCustomServer = ""
    @AppStorage(OnlinePlay.storageKey(.psp, "nickname")) private var pspNickname = ""
    @AppStorage(OnlinePlay.storageKey(.nintendoSwitch, "all")) private var switchAll = false
    @AppStorage(OnlinePlay.storageKey(.nintendoSwitch, "server")) private var switchServer = ""
    @AppStorage(OnlinePlay.storageKey(.nintendoSwitch, "customServer")) private var switchCustomServer = ""
    @AppStorage(OnlinePlay.storageKey(.nintendoSwitch, "passphrase")) private var switchPassphrase = ""
    @AppStorage(SwitchPlayerName.key) private var switchPlayerName = ""
    @AppStorage(OnlinePlay.storageKey(.gamecube, "all")) private var gamecubeAll = false
    @AppStorage(OnlinePlay.storageKey(.gamecube, "adapter")) private var gamecubeAdapter = OnlinePlay.Adapter.builtIn.rawValue
    @AppStorage(OnlinePlay.storageKey(.gamecube, "dns")) private var gamecubeDNS = ""
    @AppStorage(OnlinePlay.storageKey(.gamecube, "xlinkIP")) private var gamecubeXLinkIP = ""
    /// The console waiting for the player to read the note about community servers.
    @State private var pending: OnlinePlay.Console?

    var body: some View {
        Form {
            Section {
                Text("Online play is off until you turn it on, here for every game of a console or in a game's own settings. It uses servers run by volunteers, never Nintendo's or Sony's.")
            }
            dreamcastSection
            pspSection
            switchSection
            gamecubeSection
            serversSection
        }
        .labelStyle(.tealIcon)
        .navigationTitle("Online")
        .alert(OnlinePlay.noticeTitle.localized, isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("Turn on") {
                noticeAccepted = true
                if let pending { setAll(true, pending) }
                pending = nil
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            Text(OnlinePlay.noticeText.localized)
        }
    }

    private func allBinding(_ console: OnlinePlay.Console) -> Binding<Bool> {
        Binding(get: {
            switch console {
            case .dreamcast: dreamcastAll
            case .psp: pspAll
            case .nintendoSwitch: switchAll
            case .gamecube: gamecubeAll
            }
        }, set: { on in
            if on && !noticeAccepted { pending = console } else { setAll(on, console) }
        })
    }

    private func setAll(_ on: Bool, _ console: OnlinePlay.Console) {
        switch console {
        case .dreamcast: dreamcastAll = on
        case .psp: pspAll = on
        case .nintendoSwitch: switchAll = on
        case .gamecube: gamecubeAll = on
        }
    }

    private func toggle(_ console: OnlinePlay.Console) -> some View {
        Toggle(isOn: allBinding(console)) {
            Text(console.featureName.localized)
            Text("For every game. A game's own setting wins.")
        }
    }

    private var dreamcastSection: some View {
        Section {
            toggle(.dreamcast)
            Toggle(isOn: $dreamcastBBA) {
                Text("Broadband adapter instead of the modem")
                Text("For the few games made for the adapter. Most online games use the modem.")
            }
        } header: {
            Text(OnlinePlay.Console.dreamcast.title.localized)
        } footer: {
            Text(OnlinePlay.Console.dreamcast.help.localized)
        }
    }

    private var pspSection: some View {
        Section {
            toggle(.psp)
            Picker("Ad hoc server", selection: Binding(get: { pspServer.isEmpty ? OnlinePlay.pspServers[0].host : pspServer },
                                                     set: { pspServer = $0 })) {
                ForEach(OnlinePlay.pspServers) { server in
                    VStack(alignment: .leading) {
                        Text(server.name)
                        Text(server.detail.localized).font(.footnote).foregroundStyle(.secondary)
                    }
                    .tag(server.host)
                }
                Text("Your own server").tag(OnlinePlay.custom)
            }
            .pickerStyle(.navigationLink)
            if pspServer == OnlinePlay.custom {
                TextField("Server address", text: $pspCustomServer)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            }
            TextField("Nickname", text: Binding(get: { pspNickname }, set: { pspNickname = OnlinePlay.cleanPSPNickname($0) }))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !pspNickname.isEmpty && pspNickname.count < 3 {
                Text("A nickname needs at least 3 letters or digits.").font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text(OnlinePlay.Console.psp.title.localized)
        } footer: {
            Text(OnlinePlay.Console.psp.help.localized)
        }
    }

    private var switchSection: some View {
        Section {
            toggle(.nintendoSwitch)
            Picker("LDN server", selection: Binding(get: { switchServer == OnlinePlay.custom ? OnlinePlay.custom : OnlinePlay.switchServers[0].host },
                                                    set: { switchServer = $0 })) {
                ForEach(OnlinePlay.switchServers) { server in
                    Text(server.host).tag(server.host)
                }
                Text("Your own server").tag(OnlinePlay.custom)
            }
            if switchServer == OnlinePlay.custom {
                TextField("Server address", text: $switchCustomServer)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            }
            HStack {
                TextField("Passphrase (optional)", text: $switchPassphrase)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("New") { switchPassphrase = OnlinePlay.newPassphrase() }
                    .buttonStyle(.borderless)
            }
            if !switchPassphrase.isEmpty && !OnlinePlay.isValidPassphrase(switchPassphrase.trimmingCharacters(in: .whitespaces)) {
                Text("A passphrase looks like Ryujinx-1a2b3c4d. Tap New for one, then share it with your friends.")
                    .font(.footnote).foregroundStyle(.red)
            }
            TextField("Player name", text: Binding(get: { switchPlayerName }, set: { switchPlayerName = SwitchPlayerName.limited($0) }))
        } header: {
            Text(OnlinePlay.Console.nintendoSwitch.title.localized)
        } footer: {
            Text((OnlinePlay.Console.nintendoSwitch.help + " With no passphrase you join the public rooms for your game; with one, only players who typed the same passphrase. Other players see your player name.").localized)
        }
    }

    private var gamecubeSection: some View {
        Section {
            toggle(.gamecube)
            Picker("Adapter", selection: $gamecubeAdapter) {
                ForEach(OnlinePlay.Adapter.allCases) { adapter in
                    Text(adapter.title.localized).tag(adapter.rawValue)
                }
            }
            if gamecubeAdapter == OnlinePlay.Adapter.xlink.rawValue {
                TextField("XLink Kai computer's address", text: $gamecubeXLinkIP)
                    .keyboardType(.decimalPad)
                if !OnlinePlay.isIPv4(gamecubeXLinkIP.trimmingCharacters(in: .whitespaces)) {
                    Text("The local address of the computer running XLink Kai, such as 192.168.1.20. Without it the adapter stays unplugged.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                TextField(String(format: "DNS server (%@)".localized, OnlinePlay.defaultGameCubeDNS), text: $gamecubeDNS)
                    .keyboardType(.decimalPad)
                if !gamecubeDNS.isEmpty && !OnlinePlay.isIPv4(gamecubeDNS.trimmingCharacters(in: .whitespaces)) {
                    Text("Not an address: Schtserv's is used.").font(.footnote).foregroundStyle(.red)
                }
            }
        } header: {
            Text(OnlinePlay.Console.gamecube.title.localized)
        } footer: {
            Text(OnlinePlay.Console.gamecube.help.localized)
        }
    }

    private var serversSection: some View {
        Section {
            Link("DCNet (Dreamcast)", destination: URL(string: "https://flyca.st/")!)
            Link("PPSSPP's ad hoc server list", destination: URL(string: "https://www.ppsspp.org/docs/multiplayer/adhoc-servers/")!)
            Link("PPSSPP's infrastructure servers", destination: URL(string: "https://www.ppsspp.org/docs/multiplayer/infrastructure-servers/")!)
            Link("Ryujinx LDN server status", destination: URL(string: "https://ldn.ryujinx.app/")!)
            Link("Schtserv rules (Phantasy Star Online)", destination: URL(string: "https://www.schtserv.com/forums/app.php/schtserv-server-rules")!)
            Link("XLink Kai disclaimer and privacy", destination: URL(string: "https://www.teamxlink.co.uk/disclaimer")!)
        } header: {
            Text("Servers and their rules")
        } footer: {
            Text(OnlinePlay.noticeText.localized)
        }
    }
}

/// A game's own online switch, in Game settings, for the consoles `OnlinePlay` covers. Off or on for this game; until
/// changed, it follows Settings › Online. Turning it on the first time shows the note about community servers.
struct OnlineGameRow: View {
    let game: Game
    /// Bumped by Game settings when a controller presses confirm on this row.
    var toggleSignal = 0
    @AppStorage(OnlinePlay.noticeKey) private var noticeAccepted = false
    @State private var choice: Bool?
    @State private var asking = false

    private var console: OnlinePlay.Console? { OnlinePlay.Console(game.system) }

    private var isOn: Bool {
        guard let console else { return false }
        return noticeAccepted && (choice ?? OnlinePlay.enabledForAll(console))
    }

    var body: some View {
        if let console {
            Toggle(isOn: Binding(get: { isOn }, set: { change($0) })) {
                Text(console.featureName.localized)
                Text((choice == nil ? "Follows Settings › Online. Changes apply the next time you start this game."
                      : "For this game. Changes apply the next time you start it.").localized)
            }
            .onAppear { choice = OnlinePlay.gameChoice(game.id) }
            .onChange(of: toggleSignal) { _, _ in change(!isOn) }
            .alert(OnlinePlay.noticeTitle.localized, isPresented: $asking) {
                Button("Turn on") {
                    noticeAccepted = true
                    store(true)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(OnlinePlay.noticeText.localized)
            }
        }
    }

    private func change(_ on: Bool) {
        if on && !noticeAccepted { asking = true } else { store(on) }
    }

    private func store(_ on: Bool) {
        choice = on
        OnlinePlay.setGameChoice(on, game.id)
    }
}
