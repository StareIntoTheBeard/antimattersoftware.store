// Antimatter.swift — shared by every Antimatter Software app (canonical copy:
// antimattersoftware.store/shared/Antimatter.swift; build.sh copies it into each app).
//
// Updates: Sparkle, reading SUFeedURL / SUPublicEDKey from Info.plist.
// Licensing: Ed25519-signed keys checked offline. A key for this app or for
// "bundle" unlocks it. Keys are saved in ~/Library/Application Support/Antimatter/licenses,
// so a bundle key entered in one app unlocks the others too.
//
//   Antimatter.start(product: "notchhider", name: "NotchHider")   // at launch
//   menu.addItem(...Antimatter.menuItems())                       // status-item apps
//   AntimatterCommands()                                          // SwiftUI .commands { }
import AppKit
import CryptoKit
import Sparkle
import SwiftUI

@MainActor
enum Antimatter {
    static let publicKey = "M4EbftD5/Vx0F869JHG9lMDwcCf4A2Ev2haD0sWHk4s="
    static let trialDays = 7
    static let storeURL = URL(string: "https://shopantimatter.store/")!

    private(set) static var product = ""
    private(set) static var name = ""
    private static var updater: SPUStandardUpdaterController?

    static func start(product: String, name: String) {
        self.product = product
        self.name = name
        if updater == nil, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil {
            updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        }
        if UserDefaults.standard.object(forKey: "am.trialStart") == nil {
            UserDefaults.standard.set(Date(), forKey: "am.trialStart")
        }
        // Let the app finish launching before any license prompt.
        DispatchQueue.main.async {
            if license == nil && trialDaysLeft <= 0 { showLicenseWindow() }
        }
    }

    // MARK: Licensing

    struct License { let email: String; let product: String; let order: String }

    static var trialDaysLeft: Int {
        let start = UserDefaults.standard.object(forKey: "am.trialStart") as? Date ?? Date()
        let used = Calendar.current.dateComponents([.day], from: start, to: Date()).day ?? 0
        return max(0, trialDays - used)
    }

    private static var licenseDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Antimatter/licenses", isDirectory: true)
    }

    /// The saved license that unlocks this app, if any.
    static var license: License? {
        for p in [product, "bundle"] {
            let f = licenseDir.appendingPathComponent("\(p).key")
            if let s = try? String(contentsOf: f, encoding: .utf8), let l = verify(s), l.product == p { return l }
        }
        return nil
    }

    static func verify(_ raw: String) -> License? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("AM1-") else { return nil }
        let parts = key.dropFirst(4).split(separator: ".")
        guard parts.count == 2, let body = unb64url(String(parts[0])), let sig = unb64url(String(parts[1])),
              let pk = Data(base64Encoded: publicKey),
              let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: pk),
              pub.isValidSignature(sig, for: body),
              let j = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let e = j["e"] as? String, let p = j["p"] as? String else { return nil }
        return License(email: e, product: p, order: j["o"] as? String ?? "")
    }

    /// Saves a key if it is valid for this app. Returns the license or nil.
    @discardableResult
    static func install(_ raw: String) -> License? {
        guard let l = verify(raw), l.product == product || l.product == "bundle" else { return nil }
        try? FileManager.default.createDirectory(at: licenseDir, withIntermediateDirectories: true)
        try? raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .write(to: licenseDir.appendingPathComponent("\(l.product).key"), atomically: true, encoding: .utf8)
        return l
    }

    private static func unb64url(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }

    /// Asks for a license key. After the trial, the only ways out are a valid key or quitting.
    static func showLicenseWindow() {
        let expired = license == nil && trialDaysLeft <= 0
        NSApp.activate(ignoringOtherApps: true)
        while true {
            let alert = NSAlert()
            if let l = license {
                alert.messageText = "\(name) is licensed"
                alert.informativeText = "Licensed to \(l.email)" + (l.product == "bundle" ? " (Antimatter Bundle)." : ".")
                alert.addButton(withTitle: "OK")
                alert.runModal()
                return
            }
            alert.messageText = expired ? "Your \(name) trial has ended" : "Enter your \(name) license key"
            alert.informativeText = expired
                ? "Enter the license key from your purchase email to keep using \(name)."
                : "You have \(trialDaysLeft) day\(trialDaysLeft == 1 ? "" : "s") left in your trial. Paste the key from your purchase email."
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
            field.placeholderString = "AM1-…"
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            alert.addButton(withTitle: "Unlock")
            alert.addButton(withTitle: "Buy…")
            alert.addButton(withTitle: expired ? "Quit" : "Later")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                if install(field.stringValue) != nil { continue }   // loops round to the "is licensed" message
                let bad = NSAlert()
                bad.messageText = "That key doesn't work for \(name)"
                bad.informativeText = "Check that you pasted the whole key, starting with AM1-. Keys for another app don't unlock this one; bundle keys unlock all five."
                bad.runModal()
            case .alertSecondButtonReturn:
                NSWorkspace.shared.open(storeURL)
            default:
                if expired { NSApp.terminate(nil) }
                return
            }
        }
    }

    // MARK: Menus

    private final class Target: NSObject {
        @MainActor @objc func checkForUpdates() { Antimatter.updater?.checkForUpdates(nil) }
        @MainActor @objc func openLicense() { Antimatter.showLicenseWindow() }
    }
    private static let target = Target()

    /// "Check for Updates…" and "License…" items for a status-item menu.
    static func menuItems() -> [NSMenuItem] {
        let u = NSMenuItem(title: "Check for Updates…", action: #selector(Target.checkForUpdates), keyEquivalent: "")
        u.target = target
        u.isEnabled = updater != nil
        let l = NSMenuItem(title: license == nil ? "Enter License…" : "License…", action: #selector(Target.openLicense), keyEquivalent: "")
        l.target = target
        return [u, l]
    }

    static func checkForUpdatesNow() { updater?.checkForUpdates(nil) }
    static func openLicenseWindow() { showLicenseWindow() }
}

/// For SwiftUI apps: adds "Check for Updates…" and "License…" under the app menu.
struct AntimatterCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { Antimatter.checkForUpdatesNow() }
            Button("License…") { Antimatter.openLicenseWindow() }
        }
    }
}
