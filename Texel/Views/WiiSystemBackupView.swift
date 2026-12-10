import SwiftUI
import UniformTypeIdentifiers

/// Settings › System files › Wii: import the player's own Wii's system storage, and open the Mii Channel from it.
struct WiiSystemSection: View {
    /// File checks aren't observed: read again each time the page shows (after an import, for example).
    @State private var refresh = 0

    var body: some View {
        let _ = refresh
        Section {
            NavigationLink { WiiSystemBackupView() } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Import your Wii's system backup")
                    Text("Optional. Brings your own Wii's Miis, saves and channels, such as the Mii Channel, into Kestrel Lab.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            MiiChannelRow()
        } header: { Text("Wii") }
        .onAppear { refresh += 1 }
    }
}

/// "Open Mii Channel" when the imported NAND holds it, or why it can't open yet.
struct MiiChannelRow: View {
    var body: some View {
        if WiiNAND.miiChannelInstalled {
            if WiiNAND.coreBootsNANDTitles {
                VStack(alignment: .leading, spacing: 6) {
                    OpenMiiChannelButton()
                    Text("Miis you make there are saved with your Wii games' data, so Wii Sports, Mario Kart Wii and other games see them, and Cloud Sync carries them to your other devices.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mii Channel found")
                    Text("This build's Wii engine can't open installed channels yet. It will in a later build.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Opens the Mii Channel from the imported NAND in the Wii player, like a game.
struct OpenMiiChannelButton: View {
    let prominent: Bool
    @State private var playing: Game?
    @State private var syncToken = UUID()

    init(prominent: Bool = false) { self.prominent = prominent }

    var body: some View {
        Group {
            if prominent {
                Button(action: openChannel) { Label("Open Mii Channel", systemImage: "face.smiling") }
                    .buttonStyle(.borderedProminent)
                    // The library tints everything white; the app's mint keeps the label readable.
                    .tint(Theme.v)
                    .foregroundStyle(.black)
            } else {
                Button(action: openChannel) { Label("Open Mii Channel", systemImage: "face.smiling") }
            }
        }
        .accessibilityIdentifier("wii.openMiiChannel")
        .fullScreenCover(item: $playing, onDismiss: {
            // Cloud Sync waits while it runs, then sends the Mii file if it changed.
            TexelObjects.shared?.cloudSync.endPlaying(syncToken)
            CrashReporter.shared.gameEnded()
        }) { game in
            Group {
                PlayerView(game: game)
                    .gameExternalDisplay()
                    .onAppear { CrashReporter.shared.gameStarted(game, file: WiiNAND.miiChannelTMD) }
                    .onAppear { TexelObjects.shared?.audio.setGamePlaying(true) }
                    .onDisappear { TexelObjects.shared?.audio.setGamePlaying(false) }
                    .onAppear { ManualLibrary.shared.gameRunning = true }
                    .onDisappear { ManualLibrary.shared.gameRunning = false }
            }
            .texelEnvironment()
        }
    }

    private func openChannel() {
        guard WiiNAND.canOpenMiiChannel else { return }
        TexelObjects.shared?.cloudSync.beginPlaying(syncToken)
        playing = WiiNAND.miiChannelGame
    }
}

/// The import page: a BootMii backup (nand.bin and keys.bin) or an extracted NAND folder, both from the player's own Wii.
struct WiiSystemBackupView: View {
    private enum Pick { case backup, folder }

    @State private var pick: Pick = .backup
    @State private var picking = false
    @State private var working: String?
    @State private var plan: WiiImportPlan?
    @State private var reviewing = false
    @State private var message: String?
    @State private var refresh = 0
    @State private var syncToken = UUID()
    /// Security-scoped files or folder from the picker, held until the import ends.
    @State private var access: [URL] = []
    /// The decrypted backup, removed when the import ends.
    @State private var scratch: URL?

    var body: some View {
        let _ = refresh
        Form {
            Section {
                Text("This has to come from your own Wii. Kestrel Lab never downloads Wii system software, firmware or keys, and never connects to Nintendo. Everything is unpacked on this device.")
                    .font(.footnote)
            }
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("BootMii backup").font(.body.weight(.semibold))
                    Text("On your Wii, start BootMii from the Homebrew Channel and choose Backup. It saves nand.bin and keys.bin to the SD card. Copy both to this device (Files), then choose them here together.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Choose nand.bin and keys.bin…") { start(.backup) }
                        .buttonStyle(.bordered)
                }
                .padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Extracted NAND folder").font(.body.weight(.semibold))
                    Text("A NAND folder you already unpacked from your own Wii, for example Dolphin's Wii folder after Tools › Manage NAND › Import BootMii NAND Backup. Choose the folder that holds title, shared2 and sys.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Choose a NAND folder…") { start(.folder) }
                        .buttonStyle(.bordered)
                }
                .padding(.vertical, 4)
            } header: { Text("Import") } footer: {
                Text("Files Kestrel Lab doesn't have are added. Saves and Miis it already has are only replaced if you choose to, and anything replaced is kept in Files › Kestrel Lab › Wii import backups.")
            }
            .disabled(working != nil)
            if let working {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(working.localized).font(.subheadline)
                    }
                }
            }
            if WiiNAND.miiChannelInstalled {
                Section { MiiChannelRow() } header: { Text("Mii Channel") }
            }
        }
        .navigationTitle("Wii system backup")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking,
                      allowedContentTypes: pick == .folder ? [.folder] : [.data, .item],
                      allowsMultipleSelection: pick == .backup) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            prepare(urls, as: pick)
        }
        .sheet(isPresented: $reviewing) {
            WiiImportReviewSheet(conflicts: Binding(get: { plan?.conflicts ?? [] }, set: { plan?.conflicts = $0 }),
                                 newCount: plan?.newFiles.count ?? 0,
                                 importAction: { reviewing = false; apply() },
                                 cancelAction: { reviewing = false; finish(nil) })
                .interactiveDismissDisabled()
                .texelEnvironment()
        }
        .alert((message ?? "").localized, isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .onAppear { refresh += 1 }
    }

    private func start(_ kind: Pick) {
        if TexelObjects.shared?.cloudSync.isPlaying == true {
            message = "Close the game that's open first, then import."
            return
        }
        pick = kind
        picking = true
    }

    /// Unpacks (a BootMii backup) and compares with Kestrel Lab's NAND, off the main thread.
    private func prepare(_ urls: [URL], as kind: Pick) {
        access = urls.filter { $0.startAccessingSecurityScopedResource() }
        // Cloud Sync waits until the import is done, so it never sends a half-copied save.
        TexelObjects.shared?.cloudSync.beginPlaying(syncToken)
        working = kind == .backup ? "Decrypting your backup…" : "Reading the NAND folder…"
        Task.detached(priority: .userInitiated) {
            do {
                let made: WiiImportPlan
                var unpacked: URL?
                if kind == .backup {
                    let files = try BootMiiNAND.identify(urls)
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WiiNANDImport-" + UUID().uuidString, isDirectory: true)
                    unpacked = folder
                    do {
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        _ = try BootMiiNAND.extract(nand: files.nand, keys: files.keys, to: folder)
                    } catch {
                        try? FileManager.default.removeItem(at: folder)
                        throw error
                    }
                    made = WiiImportPlan.make(source: folder, movesFiles: true)
                } else {
                    made = WiiImportPlan.make(source: try WiiImportPlan.nandRoot(in: urls[0]), movesFiles: false)
                }
                let staged = unpacked
                await MainActor.run {
                    scratch = staged
                    plan = made
                    if made.newFiles.isEmpty && made.conflicts.isEmpty {
                        finish("Kestrel Lab already has everything in this backup.")
                    } else if made.conflicts.isEmpty {
                        apply()
                    } else {
                        working = nil
                        reviewing = true
                    }
                }
            } catch {
                let text = error.localizedDescription
                await MainActor.run { finish(text) }
            }
        }
    }

    private func apply() {
        guard let plan else { return finish(nil) }
        working = "Importing…"
        Task.detached(priority: .userInitiated) {
            let outcome = plan.apply()
            await MainActor.run {
                var parts: [String] = []
                parts.append(String(format: "%lld files added.".localized, outcome.added))
                if outcome.replaced > 0 { parts.append(String(format: "%lld files replaced; Kestrel Lab's copies are in Files › Kestrel Lab › Wii import backups.".localized, outcome.replaced)) }
                if outcome.kept > 0 { parts.append(String(format: "%lld kept as they were.".localized, outcome.kept)) }
                if outcome.failed > 0 { parts.append(String(format: "%lld files couldn't be written.".localized, outcome.failed)) }
                if WiiNAND.miiChannelInstalled {
                    parts.append(WiiNAND.coreBootsNANDTitles ? "The Mii Channel is ready.".localized
                                 : "The Mii Channel was found; this build's Wii engine can't open it yet.".localized)
                } else if !plan.hasMiiChannel {
                    parts.append("This backup has no Mii Channel.".localized)
                }
                finish(parts.joined(separator: " "))
            }
        }
    }

    /// Ends an import: lets go of the picked files, removes the decrypted copy and lets Cloud Sync run again.
    private func finish(_ text: String?) {
        for url in access { url.stopAccessingSecurityScopedResource() }
        access = []
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
        scratch = nil
        plan = nil
        working = nil
        TexelObjects.shared?.cloudSync.endPlaying(syncToken)
        refresh += 1
        if let text { message = text }
    }
}

/// What the player decides before an import replaces anything of Kestrel Lab's.
private struct WiiImportReviewSheet: View {
    @Binding var conflicts: [WiiImportPlan.Conflict]
    let newCount: Int
    let importAction: () -> Void
    let cancelAction: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(String(format: "%lld new files will be added. These differ from what Kestrel Lab already has: choose which to take from the backup. Anything you don't switch on stays as it is.".localized, newCount))
                        .font(.footnote)
                }
                Section {
                    ForEach($conflicts) { $conflict in
                        Toggle(isOn: $conflict.useBackup) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(conflict.title)
                                Text(conflict.detail).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                } header: { Text("Use the backup's copy") }
            }
            .navigationTitle("Before importing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancelAction) }
                ToolbarItem(placement: .confirmationAction) { Button("Import", action: importAction) }
            }
        }
    }
}
