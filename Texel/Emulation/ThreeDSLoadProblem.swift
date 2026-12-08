import Foundation

/// Why a 3DS game didn't start, in plain words. The 3DS core (Azahar) reports the reason as an on-screen message
/// while loading (citra_libretro.cpp, do_load_game); without this the player only saw "The core couldn't open this
/// game."
enum ThreeDSLoadProblem {
    static func explain(_ coreMessage: String?, fileName: String) -> String? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        guard let raw = coreMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            // The core said nothing: the most common cause by file type.
            if ext == "cia" {
                return "This .cia file couldn't be opened. If it's encrypted, add the keys from your own 3DS (aes_keys.txt) in Settings › System files, then add the game again: Kestrel Lab decrypts it as it's added.".localized
            }
            return nil
        }
        let message = raw.lowercased()
        if message.contains("decrypt") || message.contains("encrypted") {
            return "This game is still encrypted. Add the keys from your own 3DS (aes_keys.txt, and seeddb.bin for newer games) in Settings › System files, then add the game again: Kestrel Lab decrypts it as it's added. A copy decrypted on your console works too.".localized
        }
        if message.contains("gba virtual console") {
            return "This is a Game Boy Advance Virtual Console title, which the 3DS emulator can't run.".localized
        }
        if message.contains("format is not supported") {
            return String(format: "The 3DS emulator doesn't recognise this file (.%@). Use a decrypted .3ds, .cci, .cxi, .cia or .3dsx file.".localized, ext.isEmpty ? "?" : ext)
        }
        if message.contains("system archive") || message.contains("system files") {
            return "This game needs 3DS system data (such as the shared fonts) that isn't installed, so it can't start yet.".localized
        }
        if message.contains("system mode") || message.contains("rom metadata") || message.contains("obtain loader") {
            return "The 3DS emulator couldn't read this game's header. The file may be damaged or incomplete: try copying it again from your console.".localized
        }
        if message.contains("failed to load rom") {
            return "The 3DS emulator couldn't load this game. The file may be damaged, incomplete, or an update or DLC rather than the game itself.".localized
        }
        return nil
    }
}
