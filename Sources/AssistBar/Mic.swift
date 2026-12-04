import AVFoundation
import AudioToolbox
import HACore

/// Captures an input device as 16 kHz mono PCM16 chunks and ducks the output volume meanwhile.
/// `stop()` ends the stream and restores the volume.
final class Mic {
    var deviceUID: String?    // nil = system default
    var duckFactor: Float = 0 // 0 = don't duck
    var onLevel: (@Sendable (Float) -> Void)?  // 0...1 loudness per buffer, called on the audio thread
    var onStopped: (() -> Void)?  // called when a running capture ends
    private(set) var warning: String?  // set by start() when something fell back; shown by the caller

    private var engine: AVAudioEngine?
    private var sink: AsyncStream<Data>.Continuation?
    private let ducker = OutputDucker()

    func start() async throws -> AsyncStream<Data> {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw HAError.micDenied }
        warning = nil
        let engine = AVAudioEngine()  // fresh engine each time so a changed device always applies
        let input = engine.inputNode
        if let uid = deviceUID {
            var id = AudioDevices.deviceID(forUID: uid) ?? 0
            let ok = id != 0 && AudioUnitSetProperty(input.audioUnit!, kAudioOutputUnitProperty_CurrentDevice,
                                                     kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
            if !ok { warning = "Selected microphone unavailable, using the system default." }
        }
        let converter = PCMConverter()
        let (stream, sink) = AsyncStream<Data>.makeStream()
        let onLevel = onLevel
        input.installTap(onBus: 0, bufferSize: 4096, format: input.outputFormat(forBus: 0)) { buffer, _ in
            if let ch = buffer.floatChannelData?[0], buffer.frameLength > 0 {
                let n = Int(buffer.frameLength)
                var sum: Float = 0
                for i in 0..<n { sum += ch[i] * ch[i] }
                onLevel?(min(1, (sum / Float(n)).squareRoot() * 10))
            }
            if let pcm = try? converter.convert(buffer) { sink.yield(pcm) }
        }
        try engine.start()
        self.engine = engine
        self.sink = sink
        if duckFactor > 0 && !ducker.duck(to: duckFactor) {
            warning = (warning.map { $0 + " " } ?? "") + "Can't lower the volume on this output device."
        }
        return stream
    }

    func stop() {
        guard let sink else { return }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        sink.finish()
        self.sink = nil
        ducker.restore()
        onStopped?()
    }
}
