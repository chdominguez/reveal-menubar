import AppKit
import Carbon.HIToolbox
import SwiftUI
import UserNotifications

@main
struct RevealApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var store = Store.shared

    init() { CLI.runIfRequested() }

    var body: some Scene {
        MenuBarExtra("Reveal", systemImage: "scope") {
            MenuView().environmentObject(store)
        }
        .menuBarExtraStyle(.window)

        Window("Reveal Settings", id: "settings") {
            SettingsView().environmentObject(store)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = UNUserNotificationCenter.current()
        center.delegate = NotificationDelegate.shared
        center.requestAuthorization(options: [.alert]) { _, _ in }
        Store.shared.refreshSystems()
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Store.shared.refreshSystems() }
            }
        }
        HotKey.shared.action = { Store.shared.revealClipboard() }
        HotKey.shared.register(Store.shared.shortcut)
    }
}

/// Command line, handy for scripts and testing:
/// `--systems` lists mounted systems, `--resolve <path> [--on <system>]` prints the result,
/// `--reveal <path> [--on <system>]` also reveals it.
enum CLI {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard args.count >= 2 else { return }
        if args[1] == "--systems" {
            for s in MountedSystem.group(Mount.current()) {
                print("\(s.name)\t\(s.mounts.map(\.mountPoint).joined(separator: ", "))")
            }
            exit(0)
        }
        guard args.count >= 3, ["--resolve", "--reveal"].contains(args[1]) else { return }
        let resolver = MainActor.assumeIsolated { Store.shared.resolver }
        let outcome: Outcome, cleaned: String
        if args.count > 3 {
            guard args.count == 5, args[3] == "--on" else {
                print("usage: Reveal \(args[1]) <path> [--on <system>]")
                exit(2)
            }
            let named = MountedSystem.group(Mount.current())
                .filter { $0.name.caseInsensitiveCompare(args[4]) == .orderedSame }
            guard named.count == 1 else {
                print(named.isEmpty ? "ERROR Not mounted: \(args[4])" : "ERROR Several systems are named \(args[4])")
                exit(1)
            }
            (outcome, cleaned) = resolver.resolve(args[2], on: named[0].target)
        } else {
            (outcome, cleaned) = resolver.resolve(args[2])
        }
        let result: String
        switch outcome {
        case .revealed(let p): result = "REVEAL \(p)"
        case .parent(let p, _): result = "PARENT \(p)"
        default: result = "ERROR \(outcome.message ?? "")"
        }
        print("input:   \(args[2])\ncleaned: \(cleaned)\nresult:  \(result)")
        if args[1] == "--reveal" { Resolver.perform(outcome) }
        exit(0)
    }
}

// MARK: - Menu

struct MenuView: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow
    @State private var path = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            MenuRow(title: "Reveal Clipboard", shortcut: store.shortcut.display) {
                store.revealClipboard()
                close()
            }
            HStack(spacing: 6) {
                TextField("Path", text: $path)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submit)
                Button("Reveal", action: submit).disabled(path.isEmpty)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)

            SystemPicker()
                .padding(.horizontal, 8)
                .padding(.bottom, 4)

            if store.busy {
                Text("Looking…").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
            } else if let msg = store.message {
                Text(msg).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle)
                    .padding(.horizontal, 8)
            }

            if !store.recents.isEmpty {
                Divider().padding(.vertical, 3)
                Text("Recent").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
                ForEach(store.recents, id: \.self) { item in
                    MenuRow(title: item.path, shortcut: item.target?.name, help: item.path) {
                        store.reveal(item.path, on: item.target)
                        close()
                    }
                }
            }

            Divider().padding(.vertical, 3)
            MenuRow(title: "Settings…", shortcut: "⌘,") {
                close()
                openWindow(id: "settings")
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut(",", modifiers: .command)
            MenuRow(title: "Quit", shortcut: "⌘Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        }
        .padding(6)
        .frame(width: 340)
        .onAppear { store.refreshSystems() }
    }

    private func submit() {
        guard !path.isEmpty else { return }
        store.reveal(path, on: store.target)
        path = ""
        close()
    }

    private func close() {
        NSApp.windows.first { $0.className.contains("MenuBarExtra") }?.orderOut(nil)
    }
}

/// Where to look for the typed path: automatic, or strictly one mounted system.
struct SystemPicker: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Picker("Look in", selection: $store.target) {
            Label("Automatic", systemImage: "wand.and.stars").tag(Target?.none)
            Divider()
            ForEach(store.systems) { s in
                Label(s.name, systemImage: s.symbol).tag(Target?.some(s.target))
            }
            if let t = store.target, !store.systems.contains(where: { $0.id == t.id }) {
                Label("\(t.name) (not mounted)", systemImage: "exclamationmark.triangle").tag(Target?.some(t))
            }
        }
        .labelStyle(.titleAndIcon)
        .help("Pick a system to look only there, with no guessing")
    }
}

struct MenuRow: View {
    let title: String
    var shortcut: String? = nil
    var help: String? = nil
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 12)
                if let shortcut { Text(shortcut).foregroundStyle(hover ? .white.opacity(0.8) : .secondary) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(hover ? .white : .primary)
            .background(RoundedRectangle(cornerRadius: 4).fill(hover ? Color.accentColor : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help ?? "")
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var selection: Mapping.ID?

    var body: some View {
        Form {
            Section("Mappings") {
                Table($store.mappings, selection: $selection) {
                    TableColumn("Remote") { $m in TextField("", text: $m.remote) }
                    TableColumn("Local") { $m in TextField("", text: $m.local) }
                    TableColumn("Share") { $m in TextField("", text: $m.share) }.width(70)
                }
                .frame(height: 130)
                HStack(spacing: 4) {
                    Button { store.mappings.append(Mapping(remote: "", local: "", share: "")) } label: {
                        Image(systemName: "plus")
                    }
                    Button {
                        store.mappings.removeAll { $0.id == selection }
                        selection = nil
                    } label: { Image(systemName: "minus") }
                    .disabled(selection == nil)
                    Spacer()
                }
            }
            Section {
                TextField("Server", text: $store.server, prompt: Text("user@nas.local"))
                LabeledContent("Hotkey") { ShortcutRecorder(shortcut: $store.shortcut) }
                Toggle("Launch at login", isOn: Binding(get: { store.launchAtLogin },
                                                        set: { store.launchAtLogin = $0 }))
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "…" : shortcut.display) { recording ? stop() : start() }
            .frame(minWidth: 80)
            .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        HotKey.shared.unregister()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == UInt16(kVK_Escape) { stop(); return nil }
            let f = e.modifierFlags
            var mods: UInt32 = 0
            if f.contains(.control) { mods |= UInt32(controlKey) }
            if f.contains(.option) { mods |= UInt32(optionKey) }
            if f.contains(.shift) { mods |= UInt32(shiftKey) }
            if f.contains(.command) { mods |= UInt32(cmdKey) }
            guard mods & UInt32(controlKey | optionKey | cmdKey) != 0 else { return nil }
            shortcut = Shortcut(keyCode: UInt32(e.keyCode), modifiers: mods, key: Self.name(e))
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { recording = false; HotKey.shared.register(shortcut) }
    }

    static func name(_ e: NSEvent) -> String {
        switch Int(e.keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default:
            if let fn = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8,
                         kVK_F9, kVK_F10, kVK_F11, kVK_F12].firstIndex(of: Int(e.keyCode)) {
                return "F\(fn + 1)"
            }
            return (e.charactersIgnoringModifiers ?? "?").uppercased()
        }
    }
}
