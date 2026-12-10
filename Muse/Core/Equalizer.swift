import AVFoundation
import Foundation
import MediaToolbox
import os

/// 10-band graphic equalizer. Playback stays on AVPlayer (streams, downloads, AirPlay, lock screen
/// all unchanged): every AVPlayerItem gets an audio processing tap that runs the bands as biquad
/// peaking filters. Settings are saved and apply live to the song that is playing.
@MainActor
final class Equalizer: ObservableObject {
    static let shared = Equalizer()

    nonisolated static let frequencies = eqFrequencies
    static let maxGain: Float = 12

    struct Preset: Identifiable {
        let id: String
        /// Greek source text (translated when shown).
        let key: String
        let gains: [Float]
        var name: String { tr(key) }
    }

    static let presets: [Preset] = [
        Preset(id: "flat", key: "Επίπεδο", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        Preset(id: "bass", key: "Ενίσχυση μπάσων", gains: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        Preset(id: "bassless", key: "Λιγότερα μπάσα", gains: [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]),
        Preset(id: "treble", key: "Ενίσχυση πρίμων", gains: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
        Preset(id: "vocal", key: "Φωνή", gains: [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1]),
        Preset(id: "pop", key: "Pop", gains: [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2]),
        Preset(id: "rock", key: "Rock", gains: [5, 4, 2, -1, -2, -1, 2, 3, 4, 4]),
        Preset(id: "electronic", key: "Electronic", gains: [5, 4, 1, 0, -2, 1, 0, 1, 4, 5]),
        Preset(id: "hiphop", key: "Hip-Hop", gains: [5, 4, 2, 3, -1, -1, 1, -1, 2, 3]),
        Preset(id: "jazz", key: "Jazz", gains: [3, 2, 1, 2, -1, -1, 0, 1, 2, 3]),
        Preset(id: "classical", key: "Κλασική", gains: [4, 3, 2, 1, -1, -1, 0, 2, 3, 4]),
        Preset(id: "acoustic", key: "Ακουστική", gains: [4, 4, 3, 1, 2, 2, 3, 3, 2, 1]),
        Preset(id: "night", key: "Βραδινή ακρόαση", gains: [-3, -2, -1, 0, 1, 2, 2, 1, 0, -1]),
    ]

    @Published private(set) var enabled: Bool
    @Published private(set) var gains: [Float]
    /// Preset id, or "custom" once a band was moved by hand.
    @Published private(set) var preset: String

    private init() {
        let d = UserDefaults.standard
        enabled = d.bool(forKey: "eq.enabled")
        let saved = (d.array(forKey: "eq.gains") as? [Double])?.map { Float($0) } ?? []
        gains = saved.count == Self.frequencies.count ? saved : Array(repeating: 0, count: Self.frequencies.count)
        preset = d.string(forKey: "eq.preset") ?? "flat"
        push()
    }

    var presetName: String {
        Self.presets.first(where: { $0.id == preset })?.name ?? tr("Προσαρμοσμένο")
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        save()
    }

    func apply(_ p: Preset) {
        gains = p.gains
        preset = p.id
        save()
    }

    func setGain(_ band: Int, _ value: Float) {
        guard gains.indices.contains(band) else { return }
        let v = (max(-Self.maxGain, min(Self.maxGain, value)) * 2).rounded() / 2
        if gains[band] == v { return }
        gains[band] = v
        preset = Self.presets.first(where: { $0.gains == gains })?.id ?? "custom"
        if !enabled { enabled = true }
        save()
    }

    func reset() {
        if let flat = Self.presets.first { apply(flat) }
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(enabled, forKey: "eq.enabled")
        d.set(gains.map { Double($0) }, forKey: "eq.gains")
        d.set(preset, forKey: "eq.preset")
        push()
    }

    private func push() {
        EQParams.shared.set(gains: gains, enabled: enabled)
    }

    /* ---------------- hooking into AVPlayer ---------------- */

    /// Puts the equalizer tap on a player item (once its audio track is known). The tap is always
    /// attached and passes audio through untouched while the equalizer is off, so switching it on
    /// works mid-song.
    nonisolated static func attach(to item: AVPlayerItem) {
        Task {
            guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first,
                  let tap = makeTap() else { return }
            let params = AVMutableAudioMixInputParameters(track: track)
            params.audioTapProcessor = tap
            let mix = AVMutableAudioMix()
            mix.inputParameters = [params]
            await MainActor.run { item.audioMix = mix }
        }
    }

    nonisolated private static func makeTap() -> MTAudioProcessingTap? {
        let ctx = Unmanaged.passRetained(EQTapContext())
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: ctx.toOpaque(),
            init: eqTapInit,
            finalize: eqTapFinalize,
            prepare: eqTapPrepare,
            unprepare: eqTapUnprepare,
            process: eqTapProcess
        )
        // the iOS 26 SDK hands the tap back as a managed object; older SDKs as Unmanaged
        #if compiler(>=6.2)
        var tap: MTAudioProcessingTap?
        let err = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        guard err == noErr, let tap else {
            ctx.release()
            return nil
        }
        return tap
        #else
        var tap: Unmanaged<MTAudioProcessingTap>?
        let err = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        guard err == noErr, let tap else {
            ctx.release()
            return nil
        }
        return tap.takeRetainedValue()
        #endif
    }
}

/// Band centre frequencies (Hz), used by the UI and the audio thread.
let eqFrequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

/* ---------------- settings shared with the audio thread ---------------- */

/// The latest gains for the audio thread. The tap only takes the lock if it is free (never waits),
/// and only when the settings changed.
final class EQParams: @unchecked Sendable {
    static let shared = EQParams()

    struct State {
        var gains: [Float] = Array(repeating: 0, count: 10)
        var enabled = false
        var version = 0
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())

    func set(gains: [Float], enabled: Bool) {
        lock.withLock { s in
            s.gains = gains
            s.enabled = enabled
            s.version &+= 1
        }
    }

    /// The settings if they changed since `version` (nil if unchanged or busy right now).
    func snapshot(newerThan version: Int) -> State? {
        lock.withLockIfAvailable { s -> State? in s.version == version ? nil : s } ?? nil
    }
}

/* ---------------- the DSP (audio thread only) ---------------- */

private struct Biquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0

    /// RBJ cookbook peaking EQ, about one octave wide.
    static func peaking(freq: Float, gainDB: Float, sampleRate: Double) -> Biquad {
        if gainDB == 0 { return Biquad() }
        let fs = Float(sampleRate)
        let f = min(freq, fs * 0.45)
        let a = powf(10, gainDB / 40)
        let w0 = 2 * Float.pi * f / fs
        let alpha = sinf(w0) / (2 * 1.41)
        let cosw = cosf(w0)
        let a0 = 1 + alpha / a
        return Biquad(
            b0: (1 + alpha * a) / a0,
            b1: (-2 * cosw) / a0,
            b2: (1 - alpha * a) / a0,
            a1: (-2 * cosw) / a0,
            a2: (1 - alpha / a) / a0
        )
    }
}

private final class EQTapContext {
    var sampleRate: Double = 44100
    var channels = 2
    var interleaved = false
    var supported = false
    var version = -1
    var enabled = false
    var gains: [Float] = Array(repeating: 0, count: 10)
    var filters: [Biquad] = Array(repeating: Biquad(), count: 10)
    var active: [Int] = []
    var preamp: Float = 1
    /// z1, z2 per channel per band.
    var z: [Float] = []

    func prepare(_ f: AudioStreamBasicDescription) {
        sampleRate = f.mSampleRate > 0 ? f.mSampleRate : 44100
        channels = max(1, Int(f.mChannelsPerFrame))
        interleaved = f.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        supported = f.mFormatID == kAudioFormatLinearPCM && f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mBitsPerChannel == 32
        z = Array(repeating: 0, count: channels * filters.count * 2)
        version = -1
    }

    private func update() {
        guard let s = EQParams.shared.snapshot(newerThan: version) else { return }
        version = s.version
        if s.enabled != enabled { for i in z.indices { z[i] = 0 } }
        enabled = s.enabled
        gains = s.gains
        active = []
        for (i, freq) in eqFrequencies.enumerated() where i < gains.count {
            filters[i] = Biquad.peaking(freq: freq, gainDB: gains[i], sampleRate: sampleRate)
            if gains[i] != 0 { active.append(i) }
        }
        // lower the volume by the biggest boost so loud songs don't clip
        let boost = max(0, gains.max() ?? 0)
        preamp = powf(10, -boost / 20)
    }

    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
        guard supported, frames > 0 else { return }
        update()
        guard enabled, !active.isEmpty else { return }
        let nb = filters.count
        if interleaved {
            guard let buf = buffers.first, let raw = buf.mData else { return }
            let ch = Int(buf.mNumberChannels)
            let n = min(frames, Int(buf.mDataByteSize) / (MemoryLayout<Float>.size * max(1, ch)))
            let p = raw.assumingMemoryBound(to: Float.self)
            for c in 0..<min(ch, channels) {
                run(p + c, stride: ch, count: n, zBase: c * nb * 2)
            }
        } else {
            for (c, buf) in buffers.enumerated() where c < channels {
                guard let raw = buf.mData else { continue }
                let n = min(frames, Int(buf.mDataByteSize) / MemoryLayout<Float>.size)
                run(raw.assumingMemoryBound(to: Float.self), stride: 1, count: n, zBase: c * nb * 2)
            }
        }
    }

    private func run(_ p: UnsafeMutablePointer<Float>, stride: Int, count: Int, zBase: Int) {
        let g = preamp
        z.withUnsafeMutableBufferPointer { zs in
            filters.withUnsafeBufferPointer { fs in
                for k in 0..<count {
                    var x = p[k * stride] * g
                    for b in active {
                        let f = fs[b]
                        let zi = zBase + b * 2
                        let y = f.b0 * x + zs[zi]
                        zs[zi] = f.b1 * x - f.a1 * y + zs[zi + 1]
                        zs[zi + 1] = f.b2 * x - f.a2 * y
                        x = y
                    }
                    p[k * stride] = x
                }
            }
        }
    }
}

/* ---------------- MTAudioProcessingTap callbacks (C function pointers, no captures) ---------------- */

private func eqContext(_ tap: MTAudioProcessingTap) -> EQTapContext {
    Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
}

private let eqTapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, storageOut in
    storageOut.pointee = clientInfo
}

private let eqTapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private let eqTapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, format in
    eqContext(tap).prepare(format.pointee)
}

private let eqTapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }

private let eqTapProcess: MTAudioProcessingTapProcessCallback = { tap, frames, _, bufferList, framesOut, flagsOut in
    let err = MTAudioProcessingTapGetSourceAudio(tap, frames, bufferList, flagsOut, nil, framesOut)
    guard err == noErr else { return }
    eqContext(tap).process(UnsafeMutableAudioBufferListPointer(bufferList), frames: Int(framesOut.pointee))
}
