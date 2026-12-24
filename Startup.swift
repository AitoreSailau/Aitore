import Cocoa
import ServiceManagement

// MARK: - Opening at login
//
// Only when the user wants it: asked once, later a check mark in the menu and in the settings. macOS
// lists the app under "Login Items", where it can be switched off as well.

enum Startup {
    /// macOS 12 would need a helper program for this
    static var supported: Bool { if #available(macOS 13, *) { return true }; return false }
    /// Told after every change
    static var onChange: (() -> Void)?

    static var isOn: Bool {
        guard #available(macOS 13, *) else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    static func set(_ on: Bool) {
        guard #available(macOS 13, *) else { return }
        UserDefaults.standard.set(true, forKey: "askedStartup")
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { NSLog("Aitore: login item: \(error.localizedDescription)") }
        // Switched off in the system's own settings before: only there can it be allowed again
        if on, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        onChange?()
    }

    /// Once, and only from its final place: a login item for a copy in Downloads or on the disk image would break
    static func askOnce() {
        guard supported, !isOn, !UserDefaults.standard.bool(forKey: "askedStartup"),
              Bundle.main.bundlePath.contains("/Applications/") else { return }
        UserDefaults.standard.set(true, forKey: "askedStartup")
        let a = NSAlert()
        a.messageText = tr("Открывать Aitore при входе в систему?")
        a.informativeText = tr("Тогда после перезагрузки Mac её не придётся запускать вручную. Изменить это можно в настройках.")
        a.addButton(withTitle: tr("Открывать"))
        a.addButton(withTitle: tr("Не нужно"))
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn { set(true) }
    }
}
