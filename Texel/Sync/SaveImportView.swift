import SwiftUI
import UniformTypeIdentifiers

/// Settings › Import saves: saves from other emulators, matched to the library's games (SaveImport).
struct SaveImportView: View {
    @Environment(LibraryStore.self) private var library
    @State private var picking = false
    @State private var working = false
    @State private var scan: SaveImport.Scan?
    @State private var candidates: [SaveImport.Candidate] = []
    @State private var pending: SaveImport.Prepared?
    @State private var confirm = false
    @State private var message: String?

    private var chosen: [SaveImport.Candidate] {
        candidates.filter { $0.problem == nil && ($0.kind.matchesByID ? $0.include : $0.game != nil) }
    }

    var body: some View {
        Form {
            Section {
                Button {
                    picking = true
                } label: {
                    HStack {
                        Label("Choose files, a folder or a .zip…", systemImage: "square.and.arrow.down")
                        Spacer()
                        if working { ProgressView() }
                    }
                }
                .disabled(working)
            } footer: {
                Text("Kestrel Lab looks for saves in what you choose and matches each one to a game in your library by its file name, or by the game's ID for GameCube, PSP, 3DS and Switch saves. Quit any game that is running first.")
            }

            if let scan {
                Section {
                    if candidates.isEmpty { Text("No saves Kestrel Lab can import were found.").foregroundStyle(.secondary) }
                    ForEach($candidates) { $item in row($item) }
                } header: {
                    Text("Saves found")
                } footer: {
                    if scan.ignored > 0 {
                        Text(String(format: "%lld other files were left out.".localized, scan.ignored))
                    }
                }
                if !candidates.isEmpty {
                    Section {
                        Button {
                            prepare()
                        } label: {
                            Label(String(format: "Import %lld saves".localized, chosen.count), systemImage: "checkmark.circle")
                        }
                        .disabled(working || chosen.isEmpty)
                    } footer: {
                        Text("A save matched by its name for certain is chosen for you. Check the others and choose their game. Saves that would be replaced are copied to Save Backups first, and you're asked before anything is replaced.")
                    }
                }
            }

            Section {
                Text("Cartridge saves (.sav, .srm, .sa1) from Delta, RetroArch, Provenance, mGBA, VBA, Snes9x and others, for Game Boy, Game Boy Advance, NES, Super NES, Genesis, PC Engine and the other cartridge consoles.")
                Text("Nintendo DS: .sav from melonDS and others, and DeSmuME's .dsv, whose footer is removed. A save of an odd size is trimmed or padded to the size melonDS expects.")
                Text("Nintendo 64: RetroArch's combined .srm, or Mupen64Plus' .eep, .mpk, .sra and .fla, which are put into the game's combined save. For .sra and .fla, play the game once in Kestrel Lab first.")
                Text("PlayStation: memory cards from DuckStation, ePSXe, RetroArch and others (.mcr, .mcd, .mc, .srm), DexDrive .gme, Connectix .vgs and PSP .vmp. The card becomes the game's memory card 1.")
                Text("PS2: .ps2 memory cards from AetherSX2, NetherSX2 and PCSX2, as the game's slot 1 card in ARMSX2.")
                Text("GameCube: Dolphin .gci saves, into the memory card folder for the game's region (card A).")
                Text("PSP: PPSSPP save folders from SAVEDATA. 3DS: Citra and Azahar save folders (title/00040000/…/data).")
                Text("Switch: Ryujinx and yuzu save folders, copied into the game's own save. Start the game on this device and save in it once first.")
                Text("Not imported: save states, whole GameCube memory card images (.raw, .gcp), Saturn and Sega CD saves, and saves for a game set to the Play! PS2 core or DeSmuME (unless DeSmuME already has a save of the same size).")
                    .foregroundStyle(.secondary)
            } header: {
                Text("What can be imported")
            }
            .font(.footnote)
        }
        .labelStyle(.tealIcon)
        .navigationTitle("Import saves")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): if !urls.isEmpty { look(at: urls) }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { message = error.localizedDescription }
            }
        }
        .confirmationDialog("Replace existing saves?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Replace", role: .destructive) {
                if let pending { commit(pending) }
                pending = nil
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            Text(verbatim: replaceMessage)
        }
        .alert("Import saves", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: {
            Text(message ?? "")
        }
        .onDisappear {
            if let scan { SaveImport.discard(scan) }
            scan = nil
            candidates = []
        }
    }

    @ViewBuilder
    private func row(_ item: Binding<SaveImport.Candidate>) -> some View {
        let candidate = item.wrappedValue
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: candidate.name).lineLimit(3)
            Text(verbatim: candidate.kind.summary).font(.caption).foregroundStyle(.secondary)
            if let problem = candidate.problem {
                Text(verbatim: problem).font(.caption).foregroundStyle(.orange)
            } else if candidate.kind.matchesByID {
                Toggle(isOn: item.include) {
                    if let game = game(candidate.suggestion) {
                        Text(verbatim: game.displayTitle)
                    } else {
                        Text("No matching game in your library: it goes to the console's storage.").font(.caption)
                    }
                }
                if candidate.confidence == .unsure, candidate.suggestion != nil {
                    Text("More than one game has this ID. Check it's the right one.").font(.caption).foregroundStyle(.orange)
                }
            } else {
                Picker("Game", selection: item.game) {
                    Text("Don't import").tag(UUID?.none)
                    ForEach(options(for: candidate)) { game in
                        Text(verbatim: game.displayTitle + " · " + game.system.name).tag(UUID?.some(game.id))
                    }
                }
                .pickerStyle(.menu)
                if candidate.confidence == .unsure, candidate.game == nil, let suggestion = game(candidate.suggestion) {
                    Button {
                        item.wrappedValue.game = suggestion.id
                    } label: {
                        Text(String(format: "Probably %@. Use it?".localized, suggestion.displayTitle)).font(.caption)
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func game(_ id: UUID?) -> Game? {
        guard let id else { return nil }
        return library.games.first { $0.id == id }
    }

    private func options(for candidate: SaveImport.Candidate) -> [Game] {
        library.games.filter { candidate.systems.contains($0.system) }
            .sorted { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
    }

    private var replaceMessage: String {
        guard let pending else { return "" }
        let names = pending.replacing.prefix(6).map { $0.game }
        var text = String(format: "%lld saves already exist and will be replaced: %@.".localized,
                          pending.replacing.count, names.joined(separator: ", "))
        if pending.replacing.count > names.count { text += " …" }
        return text + " " + "Copies of them go to Save Backups first.".localized
    }

    // MARK: Steps

    private func look(at urls: [URL]) {
        if let scan { SaveImport.discard(scan) }
        scan = nil
        candidates = []
        working = true
        let entries = library.games.map { SaveImport.LibraryEntry(game: $0, file: library.fileURL(for: $0)) }
        Task.detached(priority: .userInitiated) {
            let outcome = Result { try SaveImport.scan(urls, library: entries) }
            await MainActor.run {
                working = false
                switch outcome {
                case .success(let found):
                    scan = found
                    candidates = found.candidates
                case .failure(let error): message = error.localizedDescription
                }
            }
        }
    }

    private func prepare() {
        guard let scan else { return }
        let selections = chosen.map { candidate -> SaveImport.Selection in
            let id = candidate.kind.matchesByID ? candidate.suggestion : candidate.game
            let entry = game(id).map { SaveImport.LibraryEntry(game: $0, file: library.fileURL(for: $0)) }
            return SaveImport.Selection(candidate: candidate, entry: entry)
        }
        working = true
        let staging = scan.staging
        Task.detached(priority: .userInitiated) {
            let prepared = SaveImport.prepare(selections, staging: staging)
            await MainActor.run {
                working = false
                if prepared.ready.isEmpty {
                    message = report(SaveImport.Report(skipped: prepared.skipped))
                } else if prepared.replacing.isEmpty {
                    commit(prepared)
                } else {
                    pending = prepared
                    confirm = true
                }
            }
        }
    }

    private func commit(_ prepared: SaveImport.Prepared) {
        working = true
        Task.detached(priority: .userInitiated) {
            let outcome = Result { try SaveImport.commit(prepared) }
            await MainActor.run {
                working = false
                switch outcome {
                case .success(let result):
                    message = report(result)
                    // What went in is done; the list starts again with the next pick.
                    if let scan { SaveImport.discard(scan) }
                    scan = nil
                    candidates = []
                case .failure(let error):
                    message = error.localizedDescription + "\n\n" + "Nothing was replaced.".localized
                }
            }
        }
    }

    private func report(_ result: SaveImport.Report) -> String {
        var text = result.imported.isEmpty ? "No saves were imported.".localized
            : String(format: "Imported %lld saves:".localized, result.imported.count) + "\n" + result.imported.joined(separator: "\n")
        if !result.skipped.isEmpty {
            text += "\n\n" + "Skipped:".localized + "\n" + result.skipped.map { $0.name + ": " + $0.reason }.joined(separator: "\n")
        }
        if let backup = result.backup {
            text += "\n\n" + String(format: "The saves that were replaced are in Save Backups (%@).".localized, backup.lastPathComponent)
        }
        return text
    }
}
