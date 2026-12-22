import HACore
import SwiftUI

@MainActor let model = AppModel()

@main
struct AssistBarApp: App {
    // Global model instead of @State: the Command Line Tools SDK lacks the SwiftUIMacros plugin that @State needs.
    init() { model.start(); RightClickMenu.install() }

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model)
        } label: {
            Image(nsImage: menuBarImage(model.menuBarIcon))
        }
        .menuBarExtraStyle(.window)  // window style is needed for a text field in the menu
    }
}

/// Black template glyph from the bundle (macOS tints it for light/dark). Falls back to an SF Symbol outside the .app.
func menuBarImage(_ name: String) -> NSImage {
    let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "MenuBar")
    let image = url.flatMap(NSImage.init(contentsOf:)) ?? NSImage(systemSymbolName: "mic", accessibilityDescription: nil)!
    image.size = NSSize(width: 18, height: 18)
    image.isTemplate = true
    return image
}

/// Same teal as the app icon.
let brandTeal = Color(red: 0.06, green: 0.62, blue: 0.64)

struct MenuView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let m = model.message { reply(m) }
            if model.signedIn { signedInBody } else { signInBody }
            footer
        }
        .padding(14)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear { model.cancelRecording() }
        .tint(brandTeal)
    }

    // MARK: pieces

    private var tint: Color {
        if model.phase == .listening { return .red }
        if model.phase == .thinking { return .orange }
        return model.message?.isError == true ? .red : brandTeal
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: menuBarImage(model.menuBarIcon))  // same glyph as the menu bar
                .resizable().scaledToFit().frame(width: 26, height: 26)
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(tint.gradient))
            VStack(alignment: .leading, spacing: 1) {
                Text("AssistBar").font(.headline)
                Text(model.statusText).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if model.signedIn {
                Button { model.showSettings.toggle(); fitPanel() } label: {
                    Image(systemName: model.showSettings ? "gearshape.fill" : "gearshape")
                }
                .buttonStyle(.borderless)
                .focusable(false)
                .help("Settings")
            }
        }
    }

    private func reply(_ m: AppModel.Message) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !m.isError && !model.heard.isEmpty {
                Text("“\(model.heard)”").font(.caption).foregroundStyle(.secondary)
            }
            Label { Text(m.text).textSelection(.enabled) } icon: {
                if m.isError { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            }
            if m.unreachable {
                Button(model.retrying ? "Retrying…" : "Retry") { Task { await model.retry(); fitPanel() } }
                    .controlSize(.small)
                    .disabled(model.retrying || model.phase != .idle)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(m.isError ? Color.red.opacity(0.12) : Color.primary.opacity(0.07)))
    }

    private var signedInBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "text.bubble").foregroundStyle(.secondary)
                TextField("Ask Home Assistant…", text: Bindable(model).input)
                    .textFieldStyle(.plain)
                    .onSubmit { Task { await model.sendText() } }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))

            if model.showSettings { settings }
        }
        .task { model.refreshInputs(); await model.refreshPipelines() }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 8) {
            row("Pipeline") {
                Picker("", selection: Binding(get: { model.pipelineID }, set: model.selectPipeline)) {
                    Text("Default").tag(String?.none)
                    ForEach(model.pipelines) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            row("Microphone") {
                Picker("", selection: Binding(get: { model.micUID }, set: model.selectMic)) {
                    Text("System default").tag(String?.none)
                    ForEach(model.inputs, id: \.uid) { Text($0.name).tag(Optional($0.uid)) }
                }
            }
            row("Lower music") {
                Picker("", selection: Binding(get: { model.duck }, set: model.selectDuck)) {
                    Text("Off").tag(Float(0))
                    Text("To 50%").tag(Float(0.5))
                    Text("To 25%").tag(Float(0.25))
                    Text("To 10%").tag(Float(0.1))
                }
            }
            row("Room speaker") {
                Picker("", selection: Binding(get: { model.speakerID }, set: model.selectSpeaker)) {
                    Text("None").tag(String?.none)
                    let choices = model.speakerChoices
                    ForEach(choices.music) { Text($0.name).tag(Optional($0.id)) }
                    if !choices.music.isEmpty && !choices.other.isEmpty { Divider() }
                    ForEach(choices.other) { Text($0.name).tag(Optional($0.id)) }
                }
                .frame(width: 190)  // a long player name would otherwise squeeze the row title to nothing
            }
            row("Hotkey") {
                HStack(spacing: 6) {
                    if model.hotkey != .default && !model.recordingHotkey {
                        Button { model.resetHotkey() } label: { Image(systemName: "arrow.counterclockwise") }
                            .buttonStyle(.borderless).help("Reset to \(HotkeyCombo.default.name)")
                    }
                    Button(model.recordingHotkey ? "Press shortcut…" : model.hotkey.name) { model.recordHotkey() }
                }
            }
            row("Start/stop sounds") {
                Toggle("", isOn: Binding(get: { model.soundCues }, set: model.setSoundCues))
                    .toggleStyle(.switch).controlSize(.small)
            }
            row("Notify on replies") {
                Toggle("", isOn: Binding(get: { model.notifyReplies }, set: model.setNotifyReplies))
                    .toggleStyle(.switch).controlSize(.small)
            }
            row("Launch at login") {
                Toggle("", isOn: Binding(get: { model.launchAtLogin }, set: model.setLaunchAtLogin))
                    .toggleStyle(.switch).controlSize(.small)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Spacer()
            content().labelsHidden().pickerStyle(.menu).fixedSize()
        }
    }

    private var signInBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Connect to Home Assistant to start talking to your house.")
                .font(.callout).foregroundStyle(.secondary)
            TextField("homeassistant.local:8123", text: Bindable(model).urlText)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Discover") { Task { await model.discover() } }
                Spacer()
                Button("Sign in") { Task { await model.signIn() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .disabled(model.busy)
        }
    }

    private var footer: some View {
        HStack {
            if model.signedIn { Button("Sign out") { model.signOut() } }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .foregroundStyle(.secondary)
    }
}

/// MenuBarExtra has no right-click API, so catch right-clicks on the status item's window and pop up an NSMenu.
@MainActor
final class RightClickMenu: NSObject {
    static let shared = RightClickMenu()

    static func install() {
        NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { event in
            // shortcut: relies on the private status-bar window class name, revisit if a macOS update breaks it
            guard let view = event.window?.contentView, event.window?.className.contains("StatusBar") == true else { return event }
            MainActor.assumeIsolated { NSMenu.popUpContextMenu(shared.menu(), with: event, for: view) }
            return nil
        }
    }

    private func menu() -> NSMenu {
        let m = NSMenu()
        if model.signedIn { m.addItem(item("Talk now (\(model.hotkey.name))", #selector(talk))) }
        let login = item("Launch at login", #selector(toggleLogin))
        login.state = model.launchAtLogin ? .on : .off
        m.addItem(login)
        if model.signedIn { m.addItem(item("Sign out", #selector(signOut))) }
        m.addItem(.separator())
        m.addItem(item("Quit AssistBar", #selector(quit)))
        return m
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        return i
    }

    @objc private func talk() { model.hotkeyPressed() }
    @objc private func toggleLogin() { model.setLaunchAtLogin(!model.launchAtLogin) }
    @objc private func signOut() { model.signOut() }
    @objc private func quit() { NSApp.terminate(nil) }
}

/// MenuBarExtra's window grows with its content but doesn't shrink back, which leaves a big empty panel after
/// the settings close. Resize it ourselves, keeping the top edge in place.
@MainActor
func fitPanel() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {  // after SwiftUI has laid out the new content
        guard let w = NSApp.windows.first(where: { $0.className.contains("MenuBarExtraWindow") }), let v = w.contentView else { return }
        let h = v.fittingSize.height
        var f = w.frame
        f.origin.y += f.height - h
        f.size.height = h
        w.setFrame(f, display: true)
    }
}
