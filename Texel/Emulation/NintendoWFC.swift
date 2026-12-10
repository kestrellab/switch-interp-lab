import Foundation

/// Nintendo Wi-Fi Connection for DS and Wii games, through the community servers that replaced it after Nintendo shut
/// it down in 2014 (Settings › Online › Nintendo Wi-Fi). Every server here is a community DNS server: it answers
/// Nintendo's names (nas.nintendowifi.net, *.gs.nintendowifi.net...) with that community's own servers. Nothing here
/// ever points a game at Nintendo:
/// - DS (melonDS DS, Tools/build_core_melondsds.sh): the emulated access point's DNS server is the chosen community
///   server (core option melonds_firmware_wfc_dns), so every name the game asks for is answered by that community.
///   With Nintendo Wi-Fi off, the emulated Wi-Fi has no internet at all (melonds_network_mode disabled).
/// - Wii (Dolphin, Tools/patches/dolphin-0012-kestrel-wii-wfc.patch): names under Nintendo's domains are looked up at
///   the chosen community server only, never through the phone's resolver; with Nintendo Wi-Fi off they aren't
///   resolved at all, and the core's own requests to Nintendo hosts are refused. WiiLink WFC also patches the disc at
///   boot with WiiLink's own codes (wiilink-wfc-patches.json, Tools/fetch_wiilink_wfc_patches.py).
///
/// The server list ships in the app (wfc-servers.json) and can be refreshed from Kestrel Lab's own copy of that file
/// on GitHub; a downloaded list only replaces the bundled one when every entry is a valid public IPv4 address.
enum NintendoWFC {
    struct Server: Codable, Identifiable, Hashable {
        let id: String
        let name: String
        let dns: String
        let site: String
        let bestFor: String
        let info: String
        /// DS games can use it.
        let ds: Bool
        /// How Wii games use it: "wiilink" (WiiLink's patch codes at boot), "dns" (the DNS server alone; experimental)
        /// or "none".
        let wii: String

        var patchesWiiGames: Bool { wii == "wiilink" }
        var wiiExperimental: Bool { wii == "dns" }
        var supportsWii: Bool { wii == "wiilink" || wii == "dns" }
    }

    struct ServerList: Codable {
        let version: Int
        let servers: [Server]
    }

    static let serverKey = "online.wfc.server"
    static let defaultServerID = "wiilink"

    /// Kestrel Lab's own copy of the list, the only place a refresh downloads from.
    static let refreshURL = URL(string: "https://raw.githubusercontent.com/kestrellab/switch-interp-lab/main/Texel/Resources/Online/wfc-servers.json")!

    private static var onlineFolder: URL {
        URL.applicationSupportDirectory.appending(path: "Online", directoryHint: .isDirectory)
    }

    private static var downloadedListURL: URL { onlineFolder.appending(path: "wfc-servers.json") }

    // MARK: The server list

    /// A public IPv4 address: not private, loopback, link-local, multicast or reserved.
    static func isPublicIPv4(_ text: String) -> Bool {
        guard OnlinePlay.isIPv4(text) else { return false }
        let parts = text.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        let (a, b) = (parts[0], parts[1])
        if a == 0 || a == 10 || a == 127 || a >= 224 { return false }
        if a == 169 && b == 254 { return false }
        if a == 172 && (16...31).contains(b) { return false }
        if a == 192 && b == 168 { return false }
        if a == 100 && (64...127).contains(b) { return false }
        return true
    }

    /// The usable entries of a list: valid addresses, known Wii modes, no repeated ids.
    static func usable(_ list: ServerList) -> [Server] {
        var seen = Set<String>()
        return list.servers.filter { server in
            guard !server.id.isEmpty, !server.name.isEmpty, isPublicIPv4(server.dns),
                  ["wiilink", "dns", "none"].contains(server.wii), !seen.contains(server.id) else { return false }
            seen.insert(server.id)
            return true
        }
    }

    static func decode(_ data: Data) -> ServerList? {
        try? JSONDecoder().decode(ServerList.self, from: data)
    }

    static var bundledList: ServerList? {
        guard let url = Bundle.main.url(forResource: "wfc-servers", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    static var downloadedList: ServerList? {
        guard let data = try? Data(contentsOf: downloadedListURL) else { return nil }
        return decode(data)
    }

    /// The servers to offer: a downloaded list when it is at least as new as the app's own, else the app's own.
    static func servers() -> [Server] {
        let bundled = bundledList
        if let downloaded = downloadedList, downloaded.version >= (bundled?.version ?? 0) {
            let entries = usable(downloaded)
            if !entries.isEmpty { return entries }
        }
        return bundled.map(usable) ?? []
    }

    static func chosenServer(_ defaults: UserDefaults = .standard) -> Server? {
        let all = servers()
        let id = defaults.string(forKey: serverKey) ?? defaultServerID
        return all.first { $0.id == id } ?? all.first { $0.id == defaultServerID } ?? all.first
    }

    enum RefreshError: LocalizedError {
        case unusable
        var errorDescription: String? { "The downloaded list had no usable servers. The current list is kept.".localized }
    }

    /// Downloads Kestrel Lab's copy of the list and keeps it when it is usable. Returns the number of servers.
    static func refresh() async throws -> Int {
        var request = URLRequest(url: refreshURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("KestrelLab", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let list = decode(data), !usable(list).isEmpty else {
            throw RefreshError.unusable
        }
        try FileManager.default.createDirectory(at: onlineFolder, withIntermediateDirectories: true)
        try data.write(to: downloadedListURL, options: .atomic)
        return usable(list).count
    }

    // MARK: What this build can do

    private static func frameworkBinary(_ kind: LibretroCore.Kind) -> URL {
        URL(fileURLWithPath: (Bundle.main.privateFrameworksPath ?? "") + "/\(kind.rawValue).framework/\(kind.rawValue)")
    }

    /// The DS core with Wi-Fi (melonDS DS) is in this build.
    static let dsCoreInstalled: Bool = FileManager.default.fileExists(atPath: frameworkBinary(.melondsDS).path)

    /// The Dolphin core in this build has the Wi-Fi redirect (dolphin-0012 exports `kestrel_dolphin_wfc`). Read from
    /// the core file's symbol table without loading the core.
    static let wiiCoreSupported: Bool = {
        guard let data = try? Data(contentsOf: frameworkBinary(.dolphin), options: .alwaysMapped) else { return false }
        let needle = Array("kestrel_dolphin_wfc".utf8)
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            return needle.withUnsafeBytes { n in memmem(base, raw.count, n.baseAddress!, n.count) != nil }
        }
    }()

    /// A DS game starts on melonDS DS instead of the usual DS core: Nintendo Wi-Fi is on for it and the core is here.
    static func usesDSCore(game id: UUID, _ defaults: UserDefaults = .standard) -> Bool {
        dsCoreInstalled && OnlinePlay.isOn(for: .nds, game: id, defaults)
    }

    // MARK: DS (melonDS DS)

    /// The options a DS game starts with on melonDS DS. The picture matches the usual DS core's (one layout, top
    /// screen above the touch screen unless the player chose side by side), the built-in BIOS and firmware keep the
    /// Wi-Fi login in wfcsettings.bin, and the Wi-Fi MAC address comes from this phone's own id (`dsUsername`) so
    /// players don't share the built-in firmware's.
    static func dsOptions(on: Bool, _ defaults: UserDefaults = .standard) -> [String: String] {
        let sideBySide = defaults.string(forKey: "coreOption.melonds_screen_layout") == "Left/Right"
        var options = [
            "melonds_console_mode": "ds", "melonds_boot_mode": "direct", "melonds_sysfile_mode": "builtin",
            "melonds_render_mode": "software", "melonds_touch_mode": "touch", "melonds_show_cursor": "disabled",
            "melonds_number_of_screen_layouts": "1", "melonds_screen_layout1": sideBySide ? "left-right" : "top-bottom",
            "melonds_screen_gap": "0", "melonds_firmware_username": "melonDS DS",
            "melonds_mac_address_mode": "from-username",
            "melonds_network_mode": "disabled", "melonds_firmware_wfc_dns": "0.0.0.0",
        ]
        if on, let server = chosenServer(defaults), server.ds {
            options["melonds_network_mode"] = "indirect"
            options["melonds_firmware_wfc_dns"] = server.dns
        }
        return options
    }

    /// The usual DS core keeps a game's save as <System>/<file name>.sav; melonDS DS hands it to the app as battery
    /// memory. EmulatorSession copies it in before a game starts on melonDS DS and back after every save, so the game
    /// continues where it left off on either core.
    static func dsLegacySave(launchURL: URL) -> URL {
        URL.applicationSupportDirectory.appending(path: "System", directoryHint: .isDirectory)
            .appending(path: launchURL.deletingPathExtension().lastPathComponent + ".sav")
    }

    /// RETRO_ENVIRONMENT_GET_USERNAME for melonDS DS: a fixed id made once for this phone, from which the core
    /// derives the DS's Wi-Fi MAC address. Never shown to other players (the DS's own name stays "melonDS DS").
    static let dsUsernamePointer: UnsafePointer<CChar> = {
        let defaults = UserDefaults.standard
        var id = defaults.string(forKey: "online.wfc.dsID") ?? ""
        if id.count != 16 || !id.allSatisfy(\.isHexDigit) {
            id = (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
            defaults.set(id, forKey: "online.wfc.dsID")
        }
        return UnsafePointer(strdup("kestrel-" + id)!)
    }()

    // MARK: Wii (Dolphin)

    private static var wiiPatchFolder: URL {
        URL.applicationSupportDirectory.appending(path: "System/WFC/WiiLink", directoryHint: .isDirectory)
    }

    /// Puts WiiLink's patch codes where the Dolphin core reads them (<folder>/<ID4>D<revision>.txt), once per version
    /// of the bundled file. Returns the folder, or nil when there are none.
    static func installWiiLinkPatches() -> URL? {
        let fm = FileManager.default
        guard let source = Bundle.main.url(forResource: "wiilink-wfc-patches", withExtension: "json"),
              let data = try? Data(contentsOf: source) else { return nil }
        let folder = wiiPatchFolder
        let marker = folder.appending(path: ".source.json")
        if (try? Data(contentsOf: marker)) == data { return folder }
        struct Patches: Decodable { let patches: [String: String] }
        guard let patches = try? JSONDecoder().decode(Patches.self, from: data).patches, !patches.isEmpty else { return nil }
        try? fm.removeItem(at: folder)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for (title, codes) in patches
            where title.range(of: "^[A-Z0-9]{4}D[0-9]{2}$", options: .regularExpression) != nil {
                try Data((codes + "\n").utf8).write(to: folder.appending(path: title + ".txt"), options: .atomic)
            }
            try data.write(to: marker, options: .atomic)
        } catch {
            return nil
        }
        return folder
    }

    /// The environment a Wii game starts with (dolphin-0012). Both are unset when Nintendo Wi-Fi is off, so Nintendo's
    /// names stay unresolved and no patch is applied.
    static func wiiEnvironment(on: Bool, _ defaults: UserDefaults = .standard) -> [(name: String, value: String?)] {
        guard on, let server = chosenServer(defaults), server.supportsWii else {
            return [("KESTREL_WFC_DNS", nil), ("KESTREL_WFC_GECKO_DIR", nil)]
        }
        let patches: String? = server.patchesWiiGames ? wiiPatchFolder.path : nil
        return [("KESTREL_WFC_DNS", server.dns), ("KESTREL_WFC_GECKO_DIR", patches)]
    }

    // MARK: Reset

    /// Where the consoles keep their Nintendo Wi-Fi login (the WFC user id behind every friend code).
    static var dsLoginFile: URL {
        URL.applicationSupportDirectory.appending(path: "System/melonDS DS/wfcsettings.bin")
    }

    static var wiiLoginFile: URL { WiiNAND.root.appendingPathComponent("shared2/DWC_AUTHDATA") }

    static var hasLoginData: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: dsLoginFile.path) || fm.fileExists(atPath: wiiLoginFile.path)
    }

    /// Clears the saved Nintendo Wi-Fi login of the DS (its Wi-Fi settings, which melonDS DS makes again with the
    /// community access point) and of the Wii (DWC_AUTHDATA in the NAND). The next connection makes a new login, and
    /// games' friend codes change. Game saves are left alone. Returns how many files were removed.
    @discardableResult
    static func resetLoginData() -> Int {
        let fm = FileManager.default
        var removed = 0
        for file in [dsLoginFile, wiiLoginFile] where fm.fileExists(atPath: file.path) {
            if (try? fm.removeItem(at: file)) != nil { removed += 1 }
        }
        return removed
    }
}
