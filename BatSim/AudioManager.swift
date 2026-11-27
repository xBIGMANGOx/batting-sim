import Foundation
import AVFoundation
import QuartzCore

/// Microphone "crack of the bat" detection, the announcer, and crowd sounds.
/// Crowd and chime sounds are generated in code, so there are no audio files.
final class AudioManager: NSObject {
    static let shared = AudioManager()

    /// Called on the audio thread with the host time (seconds) of a sharp crack.
    var onCrack: ((Double) -> Void)?

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let speech = AVSpeechSynthesizer()
    private let outFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var started = false
    private(set) var micAvailable = false

    // Crack detector state (audio thread only).
    private var slowRMS: Float = 0.001
    private var lastCrack: Double = 0
    private var quietUntil: Double = 0     // ignore our own sounds

    // MARK: Start

    func start(completion: @escaping (Bool) -> Void) {
        // Asking for the mic without the Info.plist text makes iOS kill the app, so check first.
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
            micAvailable = false
            configure(withMic: false)
            completion(false)
            return
        }
        AVAudioApplication.requestRecordPermission { granted in
            DispatchQueue.main.async {
                self.micAvailable = granted
                self.configure(withMic: granted)
                completion(granted)
            }
        }
    }

    private func configure(withMic: Bool) {
        guard !started else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            if withMic {
                try session.setCategory(.playAndRecord, mode: .default,
                                        options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers])
            } else {
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            }
            try session.setActive(true)
        } catch {
            print("Audio session error: \(error)")
        }

        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: outFormat)

        if withMic {
            let input = engine.inputNode
            let fmt = input.outputFormat(forBus: 0)
            if fmt.sampleRate > 0 {
                input.installTap(onBus: 0, bufferSize: 512, format: fmt) { [weak self] buffer, when in
                    self?.detectCrack(buffer, when: when)
                }
            } else {
                micAvailable = false
            }
        }
        do {
            try engine.start()
            started = true
        } catch {
            print("Audio engine error: \(error)")
        }
    }

    // MARK: Crack detection

    private func detectCrack(_ buffer: AVAudioPCMBuffer, when: AVAudioTime) {
        guard let data = buffer.floatChannelData?[0] else { return }
        let n = Int(buffer.frameLength)
        let sr = buffer.format.sampleRate
        let baseTime = when.isHostTimeValid ? AVAudioTime.seconds(forHostTime: when.hostTime) : 0
        guard baseTime > 0 else { return }

        let chunk = 64
        var i = 0
        while i + chunk <= n {
            var e: Float = 0
            for k in i..<(i + chunk) { e += data[k] * data[k] }
            let rms = sqrt(e / Float(chunk))
            let t = baseTime + Double(i) / sr
            // A crack: sudden and loud compared with the room.
            if rms > 0.03 && rms > slowRMS * 8 && t - lastCrack > 0.3 && t > quietUntil {
                lastCrack = t
                onCrack?(t)
            }
            slowRMS = slowRMS * 0.995 + rms * 0.005
            i += chunk
        }
    }

    // MARK: Announcer

    func say(_ text: String, excited: Bool = true) {
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "en-US")
        u.rate = excited ? 0.52 : 0.48
        u.pitchMultiplier = excited ? 1.15 : 1.0
        u.volume = 1
        quietUntil = CACurrentMediaTime() + 0.2 + Double(text.count) * 0.07
        speech.speak(u)
    }

    func stopTalking() { speech.stopSpeaking(at: .immediate) }

    // MARK: Crowd and chime

    /// Crowd cheer, 0 = polite, 1 = going wild.
    func cheer(intensity: Double) {
        guard started else { return }
        let secs = 1.5 + 2.5 * intensity
        play(makeCrowd(seconds: secs, intensity: intensity), length: secs)
    }

    func groan() {
        guard started else { return }
        play(makeGroan(), length: 1.4)
    }

    func chime() {
        guard started else { return }
        play(makeChime(), length: 1.2)
    }

    private func play(_ buffer: AVAudioPCMBuffer?, length: Double) {
        guard let buffer else { return }
        quietUntil = max(quietUntil, CACurrentMediaTime() + length)
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        if !player.isPlaying { player.play() }
    }

    private func makeBuffer(seconds: Double, _ fill: (Int, Double) -> Float) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(seconds * outFormat.sampleRate)
        guard let b = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: frames),
              let ch = b.floatChannelData?[0] else { return nil }
        b.frameLength = frames
        let sr = outFormat.sampleRate
        for i in 0..<Int(frames) { ch[i] = fill(i, Double(i) / sr) }
        return b
    }

    private func makeCrowd(seconds: Double, intensity: Double) -> AVAudioPCMBuffer? {
        // Many voices = band-limited noise; claps = short random bursts.
        var lp1: Float = 0, lp2: Float = 0
        var clap: Float = 0
        let loud = Float(0.25 + 0.45 * intensity)
        return makeBuffer(seconds: seconds) { _, t in
            let white = Float.random(in: -1...1)
            lp1 += 0.18 * (white - lp1)
            lp2 += 0.18 * (lp1 - lp2)
            let swell = Float(min(1, t / 0.35) * max(0, min(1, (seconds - t) / 0.9)))
            if Float.random(in: 0...1) < Float(0.0009 + 0.002 * intensity) { clap = 1 }
            clap *= 0.93
            let clapNoise = clap * Float.random(in: -1...1) * 0.5
            return (lp2 * 2.2 + clapNoise) * loud * swell
        }
    }

    private func makeGroan() -> AVAudioPCMBuffer? {
        var lp: Float = 0
        return makeBuffer(seconds: 1.4) { _, t in
            let white = Float.random(in: -1...1)
            lp += 0.06 * (white - lp)
            let env = Float(min(1, t / 0.2) * max(0, (1.4 - t) / 1.2))
            return lp * 3.0 * 0.35 * env
        }
    }

    private func makeChime() -> AVAudioPCMBuffer? {
        makeBuffer(seconds: 1.2) { _, t in
            let env = Float(exp(-3.5 * t))
            let a = sin(2 * .pi * 880 * t) + 0.5 * sin(2 * .pi * 1320 * t) + 0.25 * sin(2 * .pi * 1760 * t)
            return Float(a) * 0.25 * env
        }
    }
}
