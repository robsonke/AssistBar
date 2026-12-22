import AVFoundation
import Carbon
import AppKit
import HACore
import Observation
import ServiceManagement
import UserNotifications

/// Shows banners even though we are an accessory app that is always "frontmost".
final class NotifyDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner] }
}

@MainActor @Observable
final class AppModel {
    enum Phase { case idle, listening, thinking }
    struct Message { var text: String; var isError: Bool; var unreachable = false }  // unreachable: Retry can clear it

    var phase = Phase.idle {
        didSet {
            HUD.shared.show(phase == .listening)
            if phase == .listening && oldValue != .listening { duckSpeaker() }
            else if phase == .idle { restoreSpeakerWhenQuiet() }
            if phase == .idle { escapeListener.unregister(); level = 0 }
            else if !escapeListener.register(.escape), !escapeWarned {  // only grabbed while busy
                escapeWarned = true
                fail("Esc is used by another app, so it can't cancel. Press your hotkey to stop instead.")
            }
        }
    }
    var level: Float = 0  // live mic loudness for the HUD
    var message: Message?
    var heard = ""
    var pipelines: [Pipeline] = []
    var pipelineID = UserDefaults.standard.string(forKey: "pipeline")
    var hotkey = HotkeyCombo.stored()
    var recordingHotkey = false
    var launchAtLogin = SMAppService.mainApp.status == .enabled
    var signedIn = false
    var urlText = UserDefaults.standard.string(forKey: "baseURL") ?? ""
    var inputs: [(uid: String, name: String)] = []
    var micUID = UserDefaults.standard.string(forKey: "micUID")
    var duck = UserDefaults.standard.object(forKey: "duck") as? Float ?? 0.25  // factor of current volume; 0 = off
    var notifyReplies = UserDefaults.standard.object(forKey: "notifyReplies") as? Bool ?? true
    var soundCues = UserDefaults.standard.bool(forKey: "soundCues")  // start/stop chime, off by default
    var players: [MediaPlayer] = []
    var speakerID = UserDefaults.standard.string(forKey: "duckPlayer")  // room speaker to lower while listening
    var showSettings = false
    var input = ""
    var busy = false  // sign-in / discovery in progress
    var retrying = false

    private let session = Session()
    private let mic = Mic()
    private let hotkeyListener = Hotkey()
    private let escapeListener = Hotkey(id: 2)
    private var openSocket: HASocket?
    private var cancelled = false
    private var escapeWarned = false
    private var recorder: Any?  // key monitor while recording a new hotkey
    private var recordTimeout: Task<Void, Never>?
    private var conversation: (id: String, at: Date)?  // lets follow-up questions refer to the last one
    private let notifyDelegate = NotifyDelegate()
    private var player: AVPlayer?
    private var replyPlaying = false  // the room speaker stays lowered until the spoken reply has finished
    private var replyObservers: [NSObjectProtocol] = []
    private var replyTimeout: Task<Void, Never>?
    private var speakerTask: Task<Void, Never>?  // duck and restore run one after another, never overlapping
    private static let speakerKey = "duckedSpeaker"  // [id, original volume]; survives a crash

    /// File name in Resources/MenuBar.
    var menuBarIcon: String {
        switch phase {
        case .listening: "listening"
        case .thinking: "thinking"
        case .idle: message?.isError == true ? "error" : "idle"
        }
    }

    var statusText: String {
        switch phase {
        case .listening: "Listening…"
        case .thinking: "Thinking… (Esc cancels)"
        case .idle: signedIn ? "Ready · \(hotkey.name)" : "Not connected"
        }
    }

    func start() {
        OutputDucker.recoverAfterCrash()
        signedIn = session.isSignedIn
        restoreSpeaker()  // a crash while the speaker was lowered
        UNUserNotificationCenter.current().delegate = notifyDelegate
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        hotkeyListener.onPress = { [weak self] in MainActor.assumeIsolated { self?.hotkeyPressed() } }
        escapeListener.onPress = { [weak self] in MainActor.assumeIsolated { self?.cancelVoice() } }
        selectHotkey(hotkey)
        mic.deviceUID = micUID
        mic.onStopped = { [weak self] in MainActor.assumeIsolated { self?.chime("Tink") } }
        mic.duckFactor = duck
        mic.onLevel = { [weak self] l in DispatchQueue.main.async { MainActor.assumeIsolated { self?.level = l } } }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [mic] _ in
            mic.stop()  // never leave the volume ducked
        }
        Task { await refreshPipelines() }
    }

    // MARK: settings

    func selectHotkey(_ c: HotkeyCombo) {
        if hotkeyListener.register(c) {
            hotkey = c
            c.store()
        } else {
            fail("Hotkey \(c.name) is taken by another app. Pick a different one.")
            hotkeyListener.register(hotkey)  // keep the old one working
        }
    }

    func resetHotkey() { selectHotkey(.default) }

    /// Click again, press Esc, or wait 8 s to cancel.
    func recordHotkey() {
        guard !recordingHotkey else { return cancelRecording() }
        recordingHotkey = true
        hotkeyListener.unregister()  // otherwise the current combo would trigger instead of being recorded
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self?.captured(e) }
            return nil
        }
        recordTimeout = Task { try? await Task.sleep(for: .seconds(8)); if !Task.isCancelled { cancelRecording() } }
    }

    func cancelRecording() {
        guard recordingHotkey else { return }
        stopRecording()
        hotkeyListener.register(hotkey)
    }

    private func captured(_ e: NSEvent) {
        if e.keyCode == UInt16(kVK_Escape) { return cancelRecording() }
        guard let combo = HotkeyCombo(event: e) else { return }  // ignore keys without ⌘/⌃/⌥
        stopRecording()
        selectHotkey(combo)
    }

    private func stopRecording() {
        recordingHotkey = false
        if let recorder { NSEvent.removeMonitor(recorder) }
        recorder = nil
        recordTimeout?.cancel()
    }

    func selectPipeline(_ id: String?) {
        pipelineID = id
        conversation = nil
        UserDefaults.standard.set(id, forKey: "pipeline")
    }

    func refreshInputs() { inputs = AudioDevices.inputs() }

    func selectMic(_ uid: String?) {
        micUID = uid
        mic.deviceUID = uid
        UserDefaults.standard.set(uid, forKey: "micUID")
    }

    func selectDuck(_ factor: Float) {
        duck = factor
        mic.duckFactor = factor
        UserDefaults.standard.set(factor, forKey: "duck")
    }

    func selectSpeaker(_ id: String?) {
        speakerID = id
        UserDefaults.standard.set(id, forKey: "duckPlayer")
    }

    func setSoundCues(_ on: Bool) {
        soundCues = on
        UserDefaults.standard.set(on, forKey: "soundCues")
    }

    private func chime(_ name: String) { if soundCues { NSSound(named: name)?.play() } }

    func setNotifyReplies(_ on: Bool) {
        notifyReplies = on
        UserDefaults.standard.set(on, forKey: "notifyReplies")
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { fail("Launch at login: \(error.localizedDescription)") }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: auth

    func discover() async {
        busy = true
        defer { busy = false }
        if let url = await discoverHA() { urlText = url.absoluteString } else { fail("No Home Assistant found via Bonjour. Type the URL.") }
    }

    func signIn() async {
        guard let url = normalizeBaseURL(urlText) else { return fail("Enter a valid Home Assistant URL.") }
        busy = true
        defer { busy = false }
        do {
            try await session.signIn(baseURL: url)
            UserDefaults.standard.set(url.absoluteString, forKey: "baseURL")
            message = nil
            signedIn = true
            await refreshPipelines()
        } catch { fail(error) }
    }

    func signOut() {
        session.signOut()
        signedIn = false
        conversation = nil
        pipelines = []
        message = nil
    }

    // MARK: assist

    func refreshPipelines() async {
        guard signedIn else { return }
        do {
            pipelines = try await withSocket { try await $0.pipelines().list }
            players = try await withSocket(track: false) { try await $0.mediaPlayers() }.sorted { $0.name < $1.name }
            if message?.unreachable == true { message = nil }  // we're back; other errors (hotkey, mic) stay
        } catch { fail(error) }
    }

    func retry() async {
        retrying = true
        defer { retrying = false }
        await refreshPipelines()
    }

    // MARK: room speaker

    /// Reachable players (plus the saved choice so it never vanishes), Music Assistant ones listed apart.
    var speakerChoices: (music: [MediaPlayer], other: [MediaPlayer]) {
        let shown = players.filter { $0.available || $0.id == speakerID }.sorted { $0.name < $1.name }
        return (shown.filter(\.musicAssistant), shown.filter { !$0.musicAssistant })
    }

    private func duckSpeaker() {
        guard let id = speakerID, duck > 0, signedIn else { return }
        let prev = speakerTask
        speakerTask = Task {
            await prev?.value
            guard UserDefaults.standard.array(forKey: Self.speakerKey) == nil else { return }  // already lowered by the previous request
            await quietly { socket in
                // Only a player that is playing now; an idle or paused one is left alone.
                guard let p = try await socket.mediaPlayers().first(where: { $0.id == id && $0.playing }),
                      let v = p.volume else { return }
                UserDefaults.standard.set([id, v], forKey: Self.speakerKey)
                try await socket.setVolume(id, v * Double(self.duck))
            }
        }
    }

    /// Keeps the speaker lowered while the reply plays, so you can hear it over the music.
    private func holdForReply(_ item: AVPlayerItem) {
        guard speakerID != nil else { return }
        replyPlaying = true
        let center = NotificationCenter.default
        replyObservers = [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification].map {
            center.addObserver(forName: $0, object: item, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.endReply() } }
        }
        replyTimeout = Task { try? await Task.sleep(for: .seconds(30)); if !Task.isCancelled { endReply() } }  // never stay lowered if playback stalls
    }

    /// Stops the reply (if any) and lets the speaker come back.
    private func endReply() {
        player?.pause()
        replyObservers.forEach(NotificationCenter.default.removeObserver)
        replyObservers = []
        replyTimeout?.cancel()
        replyPlaying = false
        restoreSpeakerWhenQuiet()
    }

    private func restoreSpeakerWhenQuiet() { if phase == .idle && !replyPlaying { restoreSpeaker() } }

    private func restoreSpeaker() {
        let prev = speakerTask
        speakerTask = Task {
            await prev?.value
            guard let saved = UserDefaults.standard.array(forKey: Self.speakerKey), let id = saved.first as? String,
                  let v = saved.last as? Double else { return }
            await quietly { try await $0.setVolume(id, v) }
            UserDefaults.standard.removeObject(forKey: Self.speakerKey)
        }
    }

    /// Speaker ducking is best effort: a failure must not show an error or stop the voice run.
    private func quietly(_ body: @escaping (HASocket) async throws -> Void) async {
        try? await withSocket(track: false, body)
    }

    func hotkeyPressed() {
        switch phase {
        case .idle:
            guard signedIn else { return fail("Sign in first.") }
            endReply()  // a reply still playing from the last request
            phase = .listening  // set now, not inside the task, so a second quick press can't start another run
            Task { await runVoice() }
        case .listening: mic.stop()  // manual stop; HA still answers what it heard
        case .thinking: cancelVoice()
        }
    }

    /// Esc / hotkey while busy: drop the socket so HA never sees the audio end, then stop the mic and any reply audio.
    private func cancelVoice() {
        guard phase != .idle else { return }
        cancelled = true
        openSocket?.close()
        mic.stop()
        endReply()
    }

    func sendText() async {
        let text = input
        guard phase == .idle, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        input = ""
        heard = ""
        phase = .thinking
        await run(text: text, audio: nil)
    }

    private func runVoice() async {
        do {
            heard = ""
            chime("Pop")  // before the mic ducks the volume
            let audio = try await mic.start()
            if cancelled { mic.stop(); phase = .idle; cancelled = false; return }  // Esc hit while the mic was starting
            if let w = mic.warning { fail(w) }
            // Safety net: if HA never detects end of speech (noise, music), stop anyway so the volume comes back.
            let cap = Task { try? await Task.sleep(for: .seconds(15)); mic.stop() }
            defer { cap.cancel() }
            await run(text: nil, audio: audio)
        } catch { fail(error) }
        mic.stop()
        phase = .idle
    }

    private func run(text: String?, audio: AsyncStream<Data>?) async {
        // Watchdog: a connection that dies silently would leave us in "Thinking" forever.
        var timedOut = false
        let watchdog = Task { try? await Task.sleep(for: .seconds(45)); timedOut = true; openSocket?.close() }
        defer { watchdog.cancel() }
        do {
            try await withSocket { socket in
                // HA forgets a conversation after about 5 minutes, so don't send an older id.
                let cid = self.conversation.flatMap { Date().timeIntervalSince($0.at) < 300 ? $0.id : nil }
                try await socket.run(pipelineID: self.pipelineID, text: text, audio: audio, conversationID: cid) { await self.handle($0) }
            }
        } catch { timedOut ? fail("Home Assistant didn't answer in time.") : fail(error) }
        phase = .idle
        cancelled = false
    }

    private func handle(_ event: AssistEvent) {
        switch event {
        case .sttVadEnd: mic.stop(); phase = .thinking
        case .sttEnd(let text): heard = text
        case .intentEnd(let reply, let cid):
            if let cid { conversation = (cid, .now) }
            message = Message(text: reply, isError: false)
            if notifyReplies { notify(title: "Home Assistant", body: reply) }
        case .ttsEnd(let url):
            if let base = session.baseURL, let u = URL(string: url, relativeTo: base)?.absoluteURL {
                let item = AVPlayerItem(url: u)
                player = AVPlayer(playerItem: item)
                holdForReply(item)
                player?.play()
            }
        default: break
        }
    }

    /// Connects and authenticates; on a rejected token, refreshes once and retries.
    /// `track: false` keeps `openSocket` free for the Assist run, so Esc never closes a side connection.
    private func withSocket<T>(track: Bool = true, _ body: (HASocket) async throws -> T) async throws -> T {
        guard let base = session.baseURL else { throw HAError.notSignedIn }
        for attempt in 0..<2 {
            let socket = HASocket(baseURL: base)
            if track { openSocket = socket }
            defer { socket.close(); if track { openSocket = nil } }
            do {
                try await socket.authenticate(token: try await session.accessToken(force: attempt == 1))
                return try await body(socket)
            } catch HAError.authInvalid {
                continue
            }
        }
        session.signOut()
        throw HAError.authExpired
    }

    // MARK: errors and notifications

    private func fail(_ error: Error) {
        guard !cancelled else { return }  // the error is just our own socket close
        if case HAError.authExpired = error { signedIn = false }
        fail(error.localizedDescription)
        if case HAError.unreachable = error { message?.unreachable = true }
    }

    private func fail(_ text: String) {
        message = Message(text: text, isError: true)
        notify(title: "AssistBar error", body: text)
    }

    private func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
