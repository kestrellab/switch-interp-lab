import SwiftUI
import UniformTypeIdentifiers

struct CloudSyncView: View {
    @State private var extrasRevision = 0
    @Environment(CloudSync.self) private var sync
    @State private var pickFolder = false
    @State private var confirmDisconnect = false
    @State private var forgetting: SyncDevice?
    @State private var folderError: String?
    @State private var folderService: SyncService?
    @State private var confirmSwitch = false
    @State private var pcs: [WifiSync.Found] = []
    @State private var searchingPCs = false
    @State private var pairing: WifiSync.Found?
    @State private var pairByAddress = false
    @State private var pcAddress = ""
    @State private var pcCode = ""

    var body: some View {
        Form {
            if sync.connection == nil || sync.connection?.service == .icloud {
                Section {
                    Toggle(isOn: Binding(get: { sync.connection?.service == .icloud },
                                         set: { if $0 { sync.connectICloud() } else { confirmDisconnect = true } })) {
                        Label("iCloud (automatic)", systemImage: "icloud.fill")
                    }
                    .disabled(sync.isWorking || sync.checkingICloud)
                } footer: {
                    if sync.connection == nil && sync.icloud == .notSetUp {
                        Text(ICloudContainer.notSetUpMessage.localized)
                    } else if sync.connection == nil && sync.icloud == .unavailable {
                        Text(ICloudContainer.unavailableMessage.localized)
                    } else {
                        Text("Your games, battery saves and save states stay together on iPhone, iPad and Mac with the same Apple Account. Nothing to set up. Uses your iCloud storage. In iCloud Drive they're in the Kestrel folder, which iCloud for Windows shows too.")
                    }
                }
            }
            if sync.connection?.service == .folder && sync.icloud == .available {
                Section {
                    Button { confirmSwitch = true } label: { Label("Switch to iCloud (automatic)", systemImage: "icloud.fill") }
                        .disabled(sync.isWorking || sync.checkingICloud)
                } footer: {
                    Text("Sync through Kestrel Lab's own iCloud folder, with nothing to choose on each device. Switch each of your devices. Your current folder isn't changed or deleted.")
                }
            }
            if let connection = sync.connection {
                Section {
                    if connection.service != .icloud { LabeledContent("Service", value: connection.service.title) }
                    if let folder = connection.folderName { LabeledContent(connection.service == .wifi ? "PC" : "Folder", value: folder) }
                    Toggle("Sync automatically", isOn: Binding(get: { sync.automatic }, set: { sync.setAutomatic($0) }))
                    if let date = sync.lastSync { LabeledContent("Last sync") { Text(date, format: .dateTime.month().day().hour().minute()) } }
                    if let result = sync.lastResult, !sync.isWorking { Text(result.localized).font(.callout).foregroundStyle(.secondary) }
                    if sync.isWorking {
                        if let fraction = sync.fraction {
                            VStack(alignment: .leading, spacing: 6) {
                                ProgressView(value: fraction)
                                Text(sync.status).font(.callout).foregroundStyle(.secondary)
                            }
                        } else {
                            HStack { ProgressView(); Text(sync.status.localized) }
                        }
                        Button("Stop sync") { sync.stop() }
                    } else {
                        Button("Sync now") { sync.syncNow() }
                    }
                    if SyncLog.exists {
                        ShareLink(item: SyncLog.url) { Label("Send sync log", systemImage: "doc.text") }
                    }
                } footer: {
                    Text("Automatic sync runs when you open Kestrel Lab, import a game, or finish playing.")
                }
                Section {
                    Toggle("Choose which games sync", isOn: Binding(get: { sync.chooseGames }, set: { sync.setChooseGames($0) }))
                    if sync.chooseGames {
                        NavigationLink {
                            ChooseSyncGamesView()
                        } label: {
                            LabeledContent("Games", value: String(format: "%lld chosen".localized, sync.chosenCount))
                        }
                    }
                } header: {
                    Text("Games")
                } footer: {
                    Text(sync.chooseGames
                         ? "Only the games you pick are sent from this device or downloaded to it, with their saves. Games already in the cloud stay there."
                         : "Every game on this device is sent, and games from your other devices are downloaded here.")
                }
                Section {
                    ForEach(SyncExtraKind.allCases, id: \.self) { kind in
                        Toggle(kind.title.localized, isOn: Binding(get: { kind.isOn }, set: { on in
                            UserDefaults.standard.set(on, forKey: kind.settingKey)
                            extrasRevision += 1
                        }))
                    }
                    .id(extrasRevision)
                } header: {
                    Text("Also sync")
                } footer: {
                    Text("Your own BIOS and system files, texture packs and manuals, so another device can play straight away. A device gets the files it doesn't have; nothing is replaced or removed. Texture packs can be large.")
                }
                if !sync.conflicts.isEmpty {
                    Section("Choose a save version") {
                        ForEach(sync.conflicts) { conflict in
                            NavigationLink {
                                SaveConflictView(conflict: conflict)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(conflict.title.localized)
                                    Text(SyncSlot.title(conflict.slot)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if sync.devices.count > 1 {
                    Section {
                        ForEach(sync.devices) { device in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.name + (device.isThis ? " " + "(this device)".localized : ""))
                                    Text(String(format: "%lld games".localized, device.games))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if !device.isThis {
                                    Button("Forget", role: .destructive) { forgetting = device }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                    } header: {
                        Text("Devices")
                    } footer: {
                        Text("Every device syncing with this folder. An older copy of this phone can show up here if it was paired again; forget it so its games aren't listed twice.")
                    }
                    .disabled(sync.isWorking)
                }
                Section {
                    Button("Restore games removed from this device") { sync.syncNow(restoreRemoved: true) }
                    Button("Disconnect", role: .destructive) { confirmDisconnect = true }
                } footer: {
                    Text("Removing a game from your library keeps its cloud copy. Disconnecting keeps your games and saves on this device and in the cloud.")
                }
                .disabled(sync.isWorking)
            } else {
                Section {
                    Button { pickFolder = true } label: { Label("Choose a folder in Files", systemImage: "folder") }
                } footer: {
                    Text("Choose the same folder on each device, in iCloud Drive or a provider such as Dropbox, OneDrive or Google Drive. Kestrel Lab creates a Kestrel Lab Sync folder inside it.")
                }
                Section {
                    ForEach([SyncService.google, .dropbox], id: \.self) { service in
                        if service.configured {
                            Button { Task { await sync.connectAccount(service) } } label: {
                                Label(String(format: "Connect %@".localized, service.title), systemImage: "person.crop.circle")
                            }
                        } else {
                            Button { folderService = service } label: {
                                Label(String(format: "Use %@ in Files".localized, service.title), systemImage: "folder")
                            }
                        }
                    }
                    if sync.signingIn { ProgressView("Signing in") }
                } footer: {
                    Text("Connect the same account on each device to sync ROMs, battery saves, and save states with their screenshots.")
                }
                .disabled(sync.signingIn)
                Section {
                    ForEach(pcs) { pc in
                        Button { pcCode = ""; pairing = pc } label: { Label(pc.name, systemImage: "desktopcomputer") }
                    }
                    Button {
                        Task {
                            searchingPCs = true
                            pcs = await WifiSync.browse()
                            searchingPCs = false
                        }
                    } label: {
                        if searchingPCs { ProgressView("Looking for your PC") } else { Label("Find my PC", systemImage: "wifi") }
                    }
                    .disabled(searchingPCs)
                    Button { pcCode = ""; pairByAddress = true } label: { Label("Enter the PC's address", systemImage: "number") }
                } header: {
                    Text("Your PC (Wi-Fi)")
                } footer: {
                    Text("Sync with Kestrel Lab on your Windows PC over your home Wi-Fi, with no cloud account. On the PC, open Settings › Cloud Sync, turn on Wi-Fi sync and press Pair a phone, then type the code it shows here.")
                }
                .disabled(sync.signingIn)
            }
            if let error = sync.problem ?? folderError {
                Section("Sync needs attention") { Text(error.localized).foregroundStyle(.secondary) }
            }
        }
        .labelStyle(.tealIcon)
        .navigationTitle("Cloud Sync")
        .fileImporter(isPresented: $pickFolder, allowedContentTypes: [.folder]) { result in
            do { let url = try result.get(); folderError = nil; sync.chooseFolder(url) }
            catch let error as CocoaError where error.code == .userCancelled {}
            catch { folderError = error.localizedDescription }
        }
        .confirmationDialog(String(format: "Forget %@?".localized, forgetting?.name ?? ""),
                            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
                            titleVisibility: .visible, presenting: forgetting) { device in
            Button("Forget", role: .destructive) { sync.forget(device) }
        } message: { device in
            Text(String(format: "Its list of %lld games leaves the sync folder, so they stop showing under From your other devices. Game files stay, and nothing on this phone changes. If that device syncs again, it comes back.".localized, device.games))
        }
        .confirmationDialog("Disconnect this device from cloud sync?", isPresented: $confirmDisconnect) {
            Button("Disconnect", role: .destructive) { sync.disconnect() }
        }
        .confirmationDialog("Switch this device to iCloud (automatic)?", isPresented: $confirmSwitch, titleVisibility: .visible) {
            Button("Switch to iCloud") { sync.switchToICloud() }
        } message: {
            Text("This device uploads its games and saves to iCloud. Your current sync folder stays as it is; delete it yourself once all your devices have switched.")
        }
        .task { await sync.refreshICloud() }
        .alert(String(format: "Pair with %@".localized, pairing?.name ?? "your PC".localized),
               isPresented: Binding(get: { pairing != nil || pairByAddress }, set: { if !$0 { pairing = nil; pairByAddress = false } })) {
            if pairByAddress { TextField("Address, such as 192.168.1.20", text: $pcAddress).keyboardType(.numbersAndPunctuation) }
            TextField("Code", text: $pcCode).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("Pair") {
                let pc = pairing, address = pairByAddress ? pcAddress : nil, code = pcCode
                Task { await sync.connectPC(pc, address: address, code: code) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Type the code shown on your PC in Settings › Cloud Sync › Wi-Fi sync.")
        }
        .alert(String(format: "Use %@ in Files".localized, folderService?.title ?? "a provider".localized),
               isPresented: Binding(get: { folderService != nil }, set: { if !$0 { folderService = nil } })) {
            Button("Choose folder") { pickFolder = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Sign in to the provider’s iOS app and enable its location in Files. Choose the same folder on each device if the provider allows folder selection. Direct account sign-in requires a configured Kestrel Lab build.")
        }
    }
}

/// Which games sync: the ones on this device (sent, with their saves) and the cloud's others (downloaded here).
private struct ChooseSyncGamesView: View {
    @Environment(CloudSync.self) private var sync
    @Environment(LibraryStore.self) private var library

    var body: some View {
        Form {
            Section {
                ForEach(library.games.filter { !$0.isDemo }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) { game in
                    Toggle(isOn: Binding(get: { sync.chosenGames.contains(game.id) }, set: { sync.setChosen(game.id, $0) })) {
                        VStack(alignment: .leading) {
                            Text(game.title)
                            Text(game.system.name).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("On this device")
            } footer: {
                Text("Picked games are sent to your other devices, and their saves sync.")
            }
            if !sync.cloudGames.isEmpty {
                Section {
                    ForEach(sync.cloudGames) { game in
                        Toggle(isOn: Binding(get: { sync.chosenCloud.contains(game.key) }, set: { sync.setChosenCloud(game.key, $0) })) {
                            VStack(alignment: .leading) {
                                Text(game.title)
                                Text((GameSystem(rawValue: game.system)?.name ?? game.system) + " · " + ByteCountFormatter.string(fromByteCount: game.size, countStyle: .file))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("From your other devices")
                } footer: {
                    Text("Picked games download at the next sync.")
                }
            }
            Section {
                Button("Pick all") {
                    library.games.forEach { sync.setChosen($0.id, true) }
                    sync.cloudGames.forEach { sync.setChosenCloud($0.key, true) }
                }
                Button("Pick none") {
                    library.games.forEach { sync.setChosen($0.id, false) }
                    sync.clearChosenCloud()
                }
            }
        }
        .navigationTitle("Games to sync")
        .onDisappear { sync.syncNow() }
    }
}

private struct SaveConflictView: View {
    let conflict: SyncConflict
    @Environment(CloudSync.self) private var sync
    @Environment(\.dismiss) private var dismiss
    @State private var selected: SaveRevision?

    var body: some View {
        List {
            Section {
                ForEach(conflict.versions) { version in
                    Button { selected = version } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(version.deviceName + (version.writer == sync.connection?.id ? " " + "(this device)".localized : ""))
                            Text(version.date.formatted(date: .abbreviated, time: .standard))
                            Text(version.files.isEmpty ? "Deleted".localized : ByteCountFormatter.string(fromByteCount: version.files.values.reduce(0) { $0 + $1.size }, countStyle: .file))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: { Text(conflict.title.localized) } footer: {
                Text("These versions were changed independently. Choose the one you want to use across your devices.")
            }
        }
        .labelStyle(.tealIcon)
        .disabled(sync.isWorking)
        .navigationTitle(SyncSlot.title(conflict.slot))
        .confirmationDialog("Use this version across your devices?", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }), presenting: selected) { version in
            Button(version.files.isEmpty ? "Use deletion" : "Use this save", role: .destructive) {
                sync.syncNow(choice: SyncChoice(conflict: conflict, versionID: version.id))
                dismiss()
            }
        }
    }
}
