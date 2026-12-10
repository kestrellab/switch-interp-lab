import Foundation

/// Online play through the cores' own network code, with community servers run by volunteers:
/// - Dreamcast (Flycast): the modem or broadband adapter, through Flycast's DCNet service.
/// - PSP (PPSSPP): ad hoc ("local wireless") play through a PRO ad hoc server with relay, and infrastructure games
///   through the revival servers PPSSPP lists in its infra-dns.json.
/// - Switch (MeloNX): local wireless over the internet through a Ryujinx LDN server.
/// - GameCube (Dolphin): the broadband adapter, built in (with a DNS server, for Phantasy Star Online servers) or
///   through an XLink Kai engine on a computer on the same network.
/// - DS (melonDS DS) and Wii (Dolphin): Nintendo Wi-Fi Connection through the community servers that replaced it
///   (Wiimmfi, WiiLink WFC, AltWFC, PKMClassic), see NintendoWFC.
///
/// Everything is off until the player turns it on, in Settings › Online (every game of a console) or in a game's own
/// settings. The first time, the player reads a note about community servers (`noticeText`) and agrees. Nothing here
/// ever talks to Nintendo or Sony servers, and no core is told about any.
enum OnlinePlay {
    enum Console: String, CaseIterable, Identifiable {
        case dreamcast, psp, nintendoSwitch, gamecube, nds, wii

        var id: String { rawValue }

        init?(_ system: GameSystem) {
            switch system {
            case .dreamcast: self = .dreamcast
            case .psp: self = .psp
            case .nintendoSwitch: self = .nintendoSwitch
            case .gamecube: self = .gamecube
            case .nds: self = .nds
            case .wii: self = .wii
            default: return nil
            }
        }

        var title: String {
            switch self {
            case .dreamcast: "Dreamcast"
            case .psp: "PlayStation Portable"
            case .nintendoSwitch: "Nintendo Switch"
            case .gamecube: "GameCube"
            case .nds: "Nintendo DS"
            case .wii: "Wii"
            }
        }

        /// The switch's name, in Settings and in a game's settings.
        var featureName: String {
            switch self {
            case .dreamcast: "Online (DCNet)"
            case .psp: "Online ad hoc and infrastructure"
            case .nintendoSwitch: "Local wireless over internet"
            case .gamecube: "Broadband adapter"
            case .nds, .wii: "Nintendo Wi-Fi Connection"
            }
        }

        var help: String {
            switch self {
            case .dreamcast:
                "When a game dials out, Flycast's DCNet service connects it to the community servers. Known to work: Phantasy Star Online (ver. 1 and 2), Quake III Arena, ChuChu Rocket!, Alien Front Online, Daytona USA and about 60 more listed at flyca.st. In the game's own network settings, any dial-up login works (DCNet suggests flycast1 / password). Some games ask for their own sign-up on the server."
            case .psp:
                "Ad hoc games (Monster Hunter Freedom Unite, Tekken 6, GTA Liberty City and Vice City Stories, Dissidia, Ridge Racer and more) meet other players on the server you pick; popular servers relay the traffic, so no router setup is needed. Every player must pick the same server. Infrastructure games (WipEout Pure and Pulse, MotorStorm Arctic Edge, Medal of Honor Heroes, SOCOM Fireteam Bravo, Syphon Filter Dark Mirror, Metal Gear Solid Portable Ops, OutRun 2006, EA sports titles) use the revival servers PPSSPP lists for each game. Choose a nickname others won't mistake for someone else."
            case .nintendoSwitch:
                "Games' local wireless mode (Mario Kart 8 Deluxe, Super Smash Bros. Ultimate, Splatoon 2 and 3 local play, Animal Crossing: New Horizons, Monster Hunter Rise, Mario Party Superstars and others) reaches players on other Ryujinx-family emulators through an LDN server. Everyone needs the same game version, and a passphrase keeps a room private. Local wireless keeps the console's timing: if the game runs below full speed here, players can lose the connection. This is never Nintendo Switch Online and never connects to Nintendo."
            case .gamecube:
                "Built in: the game gets its own internet connection, with the DNS server you set. Phantasy Star Online Episode I & II and Episode III, and Homeland, connect to community servers this way (the default is Schtserv's). XLink Kai: the game's LAN traffic goes to an XLink Kai engine on a computer on the same Wi-Fi, which links it with other players. For the LAN games Mario Kart: Double Dash!!, Kirby Air Ride, 1080° Avalanche and Homeland. XLink Kai needs its own free account, made on that computer."
            case .nds:
                "DS games that used Nintendo Wi-Fi Connection (Mario Kart DS, the Pokémon games, Animal Crossing: Wild World, Tetris DS and many more) connect to the community server you pick under Nintendo Wi-Fi. In the game, choose its Nintendo WFC option; the first time, the game makes a new Wi-Fi login and friend code. Online DS games run on a second DS core (melonDS DS), which keeps your game's save but not its save states."
            case .wii:
                "Wii games that used Nintendo Wi-Fi Connection connect to the community server you pick under Nintendo Wi-Fi. With WiiLink WFC, Mario Kart Wii and about 300 other Wii discs are patched with WiiLink's own codes when they start. With the other servers, Wii games only get the DNS server, which may not be enough."
            }
        }
    }

    // MARK: Servers

    struct Server: Identifiable, Hashable {
        let host: String
        let name: String
        let detail: String
        var id: String { host }
    }

    /// Ad hoc servers from PPSSPP's own server list (assets/adhoc-servers.json, shipped as ppsspp-adhoc-servers.json),
    /// all of them relaying. socom.cc is PPSSPP's default.
    static let pspServers: [Server] = [
        Server(host: "socom.cc", name: "Socom Adhoc Server", detail: "France · PPSSPP's default · relay"),
        Server(host: "psp.mgn.pub", name: "Madness Gaming Network", detail: "Alaska, USA · relay"),
        Server(host: "psi-hate.com", name: "Psi-Hate", detail: "Minnesota, USA · relay"),
        Server(host: "eahub.eu", name: "EA Nation Hub", detail: "France · relay · mostly Medal of Honor Heroes 2 and Need for Speed"),
    ]

    /// The Ryujinx community's LDN server (Ryujinx.Common SharedConstants.DefaultLanPlayHost), linked from ryujinx.app.
    static let switchServers: [Server] = [
        Server(host: "ldn.ryujinx.app", name: "Ryujinx LDN", detail: "The Ryujinx community's server"),
    ]

    /// Schtserv's Phantasy Star Online server, Dolphin's default for the built-in adapter (MAIN_BBA_BUILTIN_DNS).
    static let defaultGameCubeDNS = "3.18.217.27"

    static let custom = "custom"

    // MARK: Stored settings

    private static func key(_ console: Console, _ name: String) -> String { "online.\(console.rawValue).\(name)" }
    private static func gameKey(_ id: UUID) -> String { "online.game." + id.uuidString }

    /// On for every game of the console.
    static func enabledForAll(_ console: Console, _ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key(console, "all"))
    }

    static func setEnabledForAll(_ on: Bool, _ console: Console, _ defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: key(console, "all"))
    }

    /// The game's own choice; nil follows Settings.
    static func gameChoice(_ id: UUID, _ defaults: UserDefaults = .standard) -> Bool? {
        defaults.object(forKey: gameKey(id)) as? Bool
    }

    static func setGameChoice(_ on: Bool?, _ id: UUID, _ defaults: UserDefaults = .standard) {
        if let on { defaults.set(on, forKey: gameKey(id)) } else { defaults.removeObject(forKey: gameKey(id)) }
    }

    /// Whether the game starts online: its own choice, else Settings', and only once the note has been read.
    static func isOn(for system: GameSystem, game id: UUID, _ defaults: UserDefaults = .standard) -> Bool {
        guard let console = Console(system), noticeAccepted(defaults) else { return false }
        return gameChoice(id, defaults) ?? enabledForAll(console, defaults)
    }

    static func string(_ console: Console, _ name: String, _ defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: key(console, name)) ?? ""
    }

    static func setString(_ value: String, _ console: Console, _ name: String, _ defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: key(console, name))
    }

    /// Storage keys, for the settings screen's @AppStorage.
    static func storageKey(_ console: Console, _ name: String) -> String { key(console, name) }

    // MARK: The note about community servers

    static let noticeKey = "online.noticeAccepted"

    static func noticeAccepted(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: noticeKey) }

    static let noticeTitle = "Community servers"
    static let noticeText = "Online play connects to servers run by volunteers, not by Kestrel Lab and not by Nintendo, Sony or Sega. The server and the other players can see your IP address, and they see the name you play under. Servers have their own rules and can go offline at any time. Cheats, save-state loading, rewind and fast-forward are off while a game plays online."

    // MARK: Values the cores get

    /// The PSP ad hoc server host: the chosen one from PPSSPP's list, or the player's own.
    static func pspServer(_ defaults: UserDefaults = .standard) -> String {
        let chosen = string(.psp, "server", defaults)
        if chosen == custom { return cleanHost(string(.psp, "customServer", defaults)) }
        return pspServers.contains { $0.host == chosen } ? chosen : pspServers[0].host
    }

    /// PPSSPP accepts a nickname of 3 to 16 letters, digits, dashes and underscores; anything else is dropped here so
    /// the core never falls back to "PPSSPP", a name many players share.
    static func cleanPSPNickname(_ text: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return String(text.filter { allowed.contains($0) }.prefix(16))
    }

    static func pspNickname(_ defaults: UserDefaults = .standard) -> String? {
        let name = cleanPSPNickname(string(.psp, "nickname", defaults))
        return name.count >= 3 ? name : nil
    }

    static func switchServer(_ defaults: UserDefaults = .standard) -> String {
        let chosen = string(.nintendoSwitch, "server", defaults)
        if chosen == custom { return cleanHost(string(.nintendoSwitch, "customServer", defaults)) }
        return switchServers[0].host
    }

    /// Ryujinx's private-room passphrases look like "Ryujinx-1a2b3c4d" (Ryujinx.Common Patterns.LdnPassphrase).
    static func isValidPassphrase(_ text: String) -> Bool {
        text.range(of: "^Ryujinx-[0-9a-f]{8}$", options: .regularExpression) != nil
    }

    static func newPassphrase() -> String { String(format: "Ryujinx-%08x", UInt32.random(in: .min ... .max)) }

    static func switchPassphrase(_ defaults: UserDefaults = .standard) -> String {
        let text = string(.nintendoSwitch, "passphrase", defaults).trimmingCharacters(in: .whitespaces)
        return isValidPassphrase(text) ? text : ""
    }

    enum Adapter: String, CaseIterable, Identifiable {
        case builtIn, xlink
        var id: String { rawValue }
        var title: String { self == .builtIn ? "Built in" : "XLink Kai" }
        /// Dolphin's EXIDeviceType for the SP1 slot (DolphinLibretro Options.cpp).
        var sp1: String { self == .builtIn ? "12" : "10" }
    }

    static func gameCubeAdapter(_ defaults: UserDefaults = .standard) -> Adapter {
        Adapter(rawValue: string(.gamecube, "adapter", defaults)) ?? .builtIn
    }

    static func gameCubeDNS(_ defaults: UserDefaults = .standard) -> String {
        let text = string(.gamecube, "dns", defaults).trimmingCharacters(in: .whitespaces)
        return isIPv4(text) ? text : defaultGameCubeDNS
    }

    static func gameCubeXLinkIP(_ defaults: UserDefaults = .standard) -> String? {
        let text = string(.gamecube, "xlinkIP", defaults).trimmingCharacters(in: .whitespaces)
        return isIPv4(text) ? text : nil
    }

    static func isIPv4(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            !part.isEmpty && part.count <= 3 && part.allSatisfy(\.isNumber) && (Int(part) ?? 256) <= 255
        }
    }

    /// A host name or address as typed: no scheme, path, port or spaces.
    static func cleanHost(_ text: String) -> String {
        var host = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let range = host.range(of: "://") { host = String(host[range.upperBound...]) }
        host = String(host.prefix { $0 != "/" && $0 != ":" && $0 != " " })
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789.-")
        return host.allSatisfy { allowed.contains($0) } ? host : ""
    }

    /// The PSP's Wi-Fi address, made once for this device so other players see the same PSP every time. Locally
    /// administered and unicast, never a real vendor's.
    static func pspMACDigits(_ defaults: UserDefaults = .standard) -> [String] {
        var digits = defaults.string(forKey: "online.psp.mac") ?? ""
        if digits.count != 12 || !digits.allSatisfy(\.isHexDigit) {
            var bytes: [UInt8] = (0..<6).map { _ in UInt8.random(in: 0...255) }
            bytes[0] = (bytes[0] & 0xFC) | 0x02
            digits = bytes.map { String(format: "%02x", $0) }.joined()
            defaults.set(digits, forKey: "online.psp.mac")
        }
        return digits.lowercased().map { String($0) }
    }

    // MARK: Launch

    /// What one game starts with: core options for libretro cores, and the environment the cores read
    /// (Tools/patches: flycast-0003, ppsspp-0003, dolphin-0009, dolphin-0012, melonx/0032; NintendoWFC).
    struct Launch {
        let isOn: Bool
        let coreOptions: [String: String]
        /// Variables to set; a nil value is unset, so nothing from an earlier game carries over.
        let environment: [(name: String, value: String?)]

        init(system: GameSystem, kind: LibretroCore.Kind?, game: UUID, defaults: UserDefaults = .standard) {
            // DS and Wii games are online only on a core that can be (NintendoWFC): melonDS DS, and a Dolphin build with
            // the Wi-Fi redirect.
            let on = OnlinePlay.isOn(for: system, game: game, defaults)
                && (system != .nds || kind == .melondsDS)
                && (system != .wii || NintendoWFC.wiiCoreSupported)
            var options: [String: String] = [:]
            var environment: [(name: String, value: String?)] = []
            switch kind {
            case .flycast?:
                // Off: no DCNet and no direct connection either (flycast-0003). UPnP is never used: it needs multicast.
                options["reicast_dcnet"] = on ? "enabled" : "disabled"
                options["reicast_upnp"] = "disabled"
                if on, system == .dreamcast, defaults.bool(forKey: OnlinePlay.key(.dreamcast, "bba")) {
                    options["reicast_emulate_bba"] = "enabled"
                }
                environment.append(("KESTREL_DC_NETWORK", on ? nil : "off"))
            case .ppsspp?:
                options["ppsspp_enable_wlan"] = on ? "enabled" : "disabled"
                options["ppsspp_enable_upnp"] = "disabled"
                options["ppsspp_enable_builtin_pro_ad_hoc_server"] = "disabled"
                let server = on ? OnlinePlay.pspServer(defaults) : ""
                environment.append(("KESTREL_PPSSPP_ADHOC_SERVER", server.isEmpty ? nil : server))
                if on {
                    for (index, digit) in OnlinePlay.pspMACDigits(defaults).enumerated() {
                        options[String(format: "ppsspp_change_mac_address%02d", index + 1)] = digit
                    }
                }
            case .melondsDS?:
                // Nintendo Wi-Fi on the DS: the emulated access point's DNS server is the chosen community server; off,
                // the emulated Wi-Fi has no internet at all (NintendoWFC.dsOptions).
                options.merge(NintendoWFC.dsOptions(on: on, defaults)) { _, wifi in wifi }
            case .dolphin?:
                // The broadband adapter is GameCube only. XLink Kai without an address has nowhere to send the
                // game's traffic: the adapter stays unplugged.
                let adapter = OnlinePlay.gameCubeAdapter(defaults)
                let xlink = OnlinePlay.gameCubeXLinkIP(defaults)
                let plugged = on && system == .gamecube && (adapter == .builtIn || xlink != nil)
                options["dolphin_gc_sp1"] = plugged ? adapter.sp1 : "255"
                let dns: String? = plugged && adapter == .builtIn ? OnlinePlay.gameCubeDNS(defaults) : nil
                let xlinkAddress: String? = plugged && adapter == .xlink ? xlink : nil
                environment.append(("KESTREL_BBA_DNS", dns))
                environment.append(("KESTREL_BBA_XLINK_IP", xlinkAddress))
                // Nintendo Wi-Fi on the Wii (dolphin-0012): the community DNS server and WiiLink's patch codes. Unset
                // for GameCube games and with Nintendo Wi-Fi off, so Nintendo's names stay unresolved.
                environment += NintendoWFC.wiiEnvironment(on: on && system == .wii, defaults)
            default:
                break
            }
            if system == .nintendoSwitch {
                let server = on ? OnlinePlay.switchServer(defaults) : ""
                let passphrase = server.isEmpty ? "" : OnlinePlay.switchPassphrase(defaults)
                environment.append(("KESTREL_SWITCH_LDN_SERVER", server.isEmpty ? nil : server))
                environment.append(("KESTREL_SWITCH_LDN_PASSPHRASE", passphrase.isEmpty ? nil : passphrase))
            }
            isOn = on
            coreOptions = options
            self.environment = environment
        }

        /// Sets the environment before the core loads the game, and puts PPSSPP's server and DNS lists in place.
        func apply(kind: LibretroCore.Kind?) {
            for item in environment {
                if let value = item.value { setenv(item.name, value, 1) } else { unsetenv(item.name) }
            }
            if kind == .ppsspp {
                OnlinePlay.installPPSSPPLists()
                OnlinePlay.setPSPNickname(isOn ? OnlinePlay.pspNickname() : nil)
            }
            if kind == .dolphin, environment.contains(where: { $0.name == "KESTREL_WFC_GECKO_DIR" && $0.value != nil }),
               NintendoWFC.installWiiLinkPatches() == nil {
                // Without the codes the game would still reach WiiLink's DNS, but unpatched: leave the folder unset.
                unsetenv("KESTREL_WFC_GECKO_DIR")
            }
        }
    }

    /// PPSSPP reads adhoc-servers.json (which servers relay) and infra-dns.json (the revival servers per game) from its
    /// folder in System (ppsspp-0003). The folder is unpacked once, so the lists are copied in separately and kept
    /// current with the app's copies.
    static func installPPSSPPLists() {
        let fm = FileManager.default
        let folder = URL.applicationSupportDirectory.appending(path: "System/PPSSPP", directoryHint: .isDirectory)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for (resource, name) in [("ppsspp-adhoc-servers", "adhoc-servers.json"), ("ppsspp-infra-dns", "infra-dns.json")] {
            guard let source = Bundle.main.url(forResource: resource, withExtension: "json"),
                  let data = try? Data(contentsOf: source) else { continue }
            let target = folder.appending(path: name)
            if (try? Data(contentsOf: target)) != data { try? data.write(to: target, options: .atomic) }
        }
    }

    /// RETRO_ENVIRONMENT_GET_USERNAME for PPSSPP: the nickname other players see. The core keeps the pointer only
    /// while loading, but the storage lives until the next game.
    private static let nicknameLock = NSLock()
    nonisolated(unsafe) private static var nicknameStorage: UnsafeMutablePointer<CChar>?

    static func setPSPNickname(_ name: String?) {
        nicknameLock.withLock {
            if let old = nicknameStorage { free(old) }
            nicknameStorage = name.flatMap { strdup($0) }
        }
    }

    static var pspNicknamePointer: UnsafePointer<CChar>? {
        nicknameLock.withLock { nicknameStorage.map { UnsafePointer($0) } }
    }
}
