import AppKit
import UniformTypeIdentifiers

/// Filer's settings as a readable JSON file, for backup or another Mac:
/// shortcut overrides (by command id), Favorites and Quick Move (as
/// paths, since bookmarks only resolve on the Mac that made them), and
/// the General settings.
nonisolated struct SettingsFile: Codable, Equatable {
    static let version = 1
    /// Plain settings that travel. Add a new setting's key here.
    static let keys = ["imageEditor", "videoEditor", "terminalApp",
                       "newWindowFolder", "blurImages", "blurOnLaunch",
                       "stripOnDrag", "homePage", "groupFileSets"]

    var app = "Filer"
    var version = Self.version
    var shortcuts: [String: Shortcut?] = [:]
    var favorites: [String] = []
    var quickMove: [String] = []
    var settings: [String: Value] = [:]

    /// A setting's value: the General settings are all text or on/off.
    enum Value: Codable, Equatable {
        case bool(Bool), text(String)

        init(from d: Decoder) throws {
            let c = try d.singleValueContainer()
            if let b = try? c.decode(Bool.self) { self = .bool(b) }
            else { self = .text(try c.decode(String.self)) }
        }

        func encode(to e: Encoder) throws {
            var c = e.singleValueContainer()
            switch self {
            case .bool(let b): try c.encode(b)
            case .text(let s): try c.encode(s)
            }
        }
    }
}

extension SettingsFile {
    /// What is in effect now.
    static func current(_ d: UserDefaults = .standard) -> SettingsFile {
        var f = SettingsFile()
        f.shortcuts = Shortcuts.shared.overrides
        f.favorites = Places.shared.favorites.map(\.path)
        f.quickMove = Places.shared.quickMove.map(\.path)
        for k in keys {
            switch d.object(forKey: k) {
            case let b as Bool: f.settings[k] = .bool(b)
            case let s as String: f.settings[k] = .text(s)
            default: break
            }
        }
        return f
    }

    /// Applies the file. Shortcuts for commands this version no longer
    /// has are skipped and returned by title; commands added since keep
    /// their defaults unless an imported key takes theirs. Folders that
    /// don't exist on this Mac are skipped too.
    @discardableResult
    func apply(_ d: UserDefaults = .standard) -> [String] {
        let skipped = Shortcuts.shared.replace(with: shortcuts)
        let fm = FileManager.default
        func folders(_ paths: [String]) -> [URL] {
            paths.filter { fm.fileExists(atPath: $0) }
                .map { URL(fileURLWithPath: $0) }
        }
        Places.shared.setFavorites(folders(favorites))
        Places.shared.setQuickMove(Array(folders(quickMove).prefix(9)))
        for (k, v) in settings where Self.keys.contains(k) {
            switch v {
            case .bool(let b): d.set(b, forKey: k)
            case .text(let s): d.set(s, forKey: k)
            }
        }
        return skipped
    }

    static func read(_ url: URL) throws -> SettingsFile {
        let f = try JSONDecoder().decode(
            SettingsFile.self, from: Data(contentsOf: url))
        guard f.app == "Filer", f.version <= version else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [
                NSLocalizedDescriptionKey: "This isn't a Filer settings "
                    + "file, or it comes from a newer Filer."])
        }
        return f
    }

    func write(_ url: URL) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: url, options: .atomic)
    }
}

/// Filer › Export Settings… and Import Settings…
enum SettingsTransfer {
    static func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Filer Settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try SettingsFile.current().write(url) }
        catch { NSAlert(error: error).runModal() }
    }

    static func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let skipped = try SettingsFile.read(url).apply()
            guard !skipped.isEmpty else { return }
            let alert = NSAlert()
            alert.messageText = "Settings imported"
            alert.informativeText = "These shortcuts were skipped because "
                + "Filer no longer has those commands: "
                + skipped.sorted().joined(separator: ", ")
            alert.runModal()
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
