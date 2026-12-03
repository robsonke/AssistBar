import AVFoundation
import CoreAudio

enum AudioDevices {
    /// Input devices; `uniqueID` is the CoreAudio device UID, stable across replugs.
    static func inputs() -> [(uid: String, name: String)] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
            .devices.map { ($0.uniqueID, $0.localizedName) }
    }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        var cfUID = uid as CFString
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = address(kAudioHardwarePropertyTranslateUIDToDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain)
        let status = withUnsafeMutablePointer(to: &cfUID) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                       UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
        }
        return status == noErr && id != 0 ? id : nil
    }

    static func uid(of device: AudioDeviceID) -> String? {
        var addr = address(kAudioDevicePropertyDeviceUID, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &uid) == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }

    static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                        _ element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }
}

/// Lowers the default output volume while listening; `restore()` puts it back.
final class OutputDucker {
    private var device = AudioDeviceID(0)
    private var saved: [(element: UInt32, volume: Float32)] = []
    private static let key = "duckedVolume"  // survives a crash so the next launch can put the volume back

    /// Call once at launch: if the last run died while ducked, restore the original volume.
    static func recoverAfterCrash() {
        guard let d = UserDefaults.standard.dictionary(forKey: key), let uid = d["uid"] as? String,
              let els = d["els"] as? [Int], let vols = d["vols"] as? [Double], let dev = AudioDevices.deviceID(forUID: uid) else {
            return UserDefaults.standard.removeObject(forKey: key)
        }
        let ducker = OutputDucker()
        ducker.device = dev
        for (el, v) in zip(els, vols) { ducker.setVolume(UInt32(el), Float32(v)) }
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// Returns false when the output device has no settable volume (some HDMI/Bluetooth outputs).
    @discardableResult
    func duck(to factor: Float) -> Bool {
        guard saved.isEmpty else { return true }
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioDevices.address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr else { return false }
        device = dev
        // Main volume (element 0) if present, otherwise left and right channels.
        for elements: [UInt32] in [[0], [1, 2]] {
            let found = elements.compactMap { el in volume(el).map { (el, $0) } }
            guard found.count == elements.count else { continue }
            for (el, v) in found { saved.append((el, v)); setVolume(el, v * factor) }
            if let uid = AudioDevices.uid(of: dev) {
                UserDefaults.standard.set(["uid": uid, "els": saved.map { Int($0.element) }, "vols": saved.map { Double($0.volume) }], forKey: Self.key)
            }
            return true
        }
        return false
    }

    func restore() {
        for (el, v) in saved { setVolume(el, v) }
        saved = []
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    private func volume(_ element: UInt32) -> Float32? {
        var addr = AudioDevices.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, element)
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &addr),
              AudioObjectIsPropertySettable(device, &addr, &settable) == noErr, settable.boolValue else { return nil }
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }

    private func setVolume(_ element: UInt32, _ value: Float32) {
        var addr = AudioDevices.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, element)
        var v = value
        AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
    }
}
