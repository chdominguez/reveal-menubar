import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI
import UserNotifications

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32   // Carbon modifier mask
    var key: String

    static let `default` = Shortcut(keyCode: UInt32(kVK_ANSI_F),
                                    modifiers: UInt32(controlKey | optionKey | cmdKey),
                                    key: "F")

    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + key
    }
}

struct Recent: Codable, Hashable {
    var path: String
    var target: Target?   // nil: automatic
}

@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    private let d = UserDefaults.standard

    @Published var mappings: [Mapping] { didSet { save(mappings, "mappings") } }
    @Published var server: String { didSet { d.set(server, forKey: "server") } }
    @Published var recents: [Recent] { didSet { save(recents, "recents") } }
    /// System the typed path is looked up on; nil means automatic.
    @Published var target: Target? { didSet { save(target, "target") } }
    @Published private(set) var systems: [MountedSystem] = []
    @Published var shortcut: Shortcut { didSet { save(shortcut, "shortcut"); HotKey.shared.register(shortcut) } }
    @Published var message: String?
    @Published var busy = false

    private init() {
        mappings = Self.load("mappings") ?? []
        server = UserDefaults.standard.string(forKey: "server") ?? ""
        recents = Self.load("recents")
            ?? (UserDefaults.standard.stringArray(forKey: "history") ?? []).map { Recent(path: $0) }   // 1.0 beta format
        target = Self.load("target")
        shortcut = Self.load("shortcut") ?? .default
    }

    static func load<T: Decodable>(_ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ v: T, _ key: String) {
        d.set(try? JSONEncoder().encode(v), forKey: key)
    }

    var resolver: Resolver { Resolver(mappings: mappings, server: server) }

    func refreshSystems() { systems = MountedSystem.group(Mount.current()) }

    // MARK: Actions

    func revealClipboard() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first {
            reveal(url.path)
        } else if let s = pb.string(forType: .string) {
            reveal(s)
        } else {
            report("Clipboard is empty")
        }
    }

    func reveal(_ raw: String, on target: Target? = nil) {
        let resolver = self.resolver
        busy = true
        message = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let (outcome, cleaned) = target.map { resolver.resolve(raw, on: $0) } ?? resolver.resolve(raw)
            DispatchQueue.main.async {
                self.busy = false
                Resolver.perform(outcome)
                switch outcome {
                case .revealed, .parent:
                    self.remember(Recent(path: cleaned, target: target))
                default: break
                }
                if let msg = outcome.message { self.report(msg) }
            }
        }
    }

    private func remember(_ item: Recent) {
        recents = Array(([item] + recents.filter { $0 != item }).prefix(10))
    }

    func report(_ text: String) {
        message = text
        let content = UNMutableNotificationContent()
        content.title = "Reveal"
        content.body = text
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {
                report("Login item: \(error.localizedDescription)")
            }
            objectWillChange.send()
        }
    }
}

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }
}

// MARK: - Global hotkey (Carbon, no Accessibility permission)

final class HotKey {
    static let shared = HotKey()
    var action: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handlerInstalled = false

    func register(_ s: Shortcut) {
        unregister()
        if !handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                     eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.shared.action?() }
                return noErr
            }, 1, &spec, nil, nil)
            handlerInstalled = true
        }
        let id = EventHotKeyID(signature: OSType(0x5256_4C21), id: 1)
        let status = RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status != noErr {
            NSLog("Reveal: hotkey registration failed (\(status))")
        }
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}
