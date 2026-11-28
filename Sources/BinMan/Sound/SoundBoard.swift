import AppKit
import AVFoundation
import BinManCore
import os

/// Plays Bin Man's synthesized sounds. Quiet by design: every effect has a modest ceiling
/// (`SoundEffect.peak`), the user's volume scales that, and nothing plays unless sounds are on
/// and someone can see him (the window is on screen, or the app is in front). So a bin day that
/// runs while you're elsewhere stays silent.
///
/// The audio engine starts on the first sound and stops after a few idle seconds, so it costs
/// nothing while nothing's playing.
@MainActor
final class SoundBoard {
    /// Whether sounds are on, and how loud (0…1).
    var settings: () -> (on: Bool, volume: Double) = { (false, 0) }
    /// Whether anyone's looking.
    var audible: () -> Bool = { false }

    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []
    private var buffers: [SoundEffect: AVAudioPCMBuffer] = [:]
    private var lastPlayed: [SoundEffect: Date] = [:]
    private var nextVoice = 0
    private var idleStop: Task<Void, Never>?
    private let format = AVAudioFormat(standardFormatWithSampleRate: Chiptune.sampleRate, channels: 1)
    private let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "sound")

    /// Effects that can't overlap themselves: a second lorry while the first is still going is noise.
    private static let minimumGap: [SoundEffect: Double] = [.lorry: 3.2, .fanfare: 0.8, .jingle: 0.5, .snore: 3, .lid: 0.25,
                                                                  .land: 0.12, .honk: 1.5, .best: 1]

    func play(_ effect: SoundEffect) {
        let (on, volume) = settings()
        guard on, volume > 0.001, audible() else { return }
        let now = Date()
        if let gap = Self.minimumGap[effect], let last = lastPlayed[effect], now.timeIntervalSince(last) < gap { return }
        lastPlayed[effect] = now
        guard let engine = startedEngine(), let buffer = buffer(for: effect) else { return }
        // Round the four voices, so a new sound only cuts off the oldest one.
        let player = players[nextVoice % players.count]
        nextVoice += 1
        player.stop()
        player.volume = Float(volume)
        player.scheduleBuffer(buffer, at: nil, options: [])
        if !player.isPlaying { player.play() }
        _ = engine
        scheduleIdleStop(after: Double(buffer.frameLength) / Chiptune.sampleRate + 4)
    }

    /// Lets go of the audio hardware (window closed, app quitting).
    func stop() {
        idleStop?.cancel()
        players.forEach { $0.stop() }
        engine?.stop()
    }

    private func startedEngine() -> AVAudioEngine? {
        if let engine, engine.isRunning { return engine }
        guard let format else { return nil }
        let engine = self.engine ?? AVAudioEngine()
        if self.engine == nil {
            for _ in 0..<4 {
                let player = AVAudioPlayerNode()
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: format)
                players.append(player)
            }
            self.engine = engine
        }
        do {
            engine.prepare()
            try engine.start()
            return engine
        } catch {
            log.error("Couldn't start sound: \(error.localizedDescription, privacy: .private)")
            return nil
        }
    }

    private func buffer(for effect: SoundEffect) -> AVAudioPCMBuffer? {
        if let cached = buffers[effect] { return cached }
        guard let format else { return nil }
        let samples = Chiptune.render(effect)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { channel.update(from: base, count: samples.count) }
        }
        buffers[effect] = buffer
        return buffer
    }

    /// Stops the engine once the last sound has had time to finish. (A player node reports
    /// `isPlaying` until it's stopped, whether or not anything's left in it, so go by the clock.)
    private func scheduleIdleStop(after seconds: Double) {
        let until = Date().addingTimeInterval(seconds)
        if let idleUntil, idleUntil > until { return }
        idleUntil = until
        idleStop?.cancel()
        idleStop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.players.forEach { $0.stop() }
            self.engine?.stop()
            self.idleUntil = nil
        }
    }

    private var idleUntil: Date?
}
