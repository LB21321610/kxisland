//
//  MusicAudioTap.swift
//  boringNotch
//
//  kxisland: lets the closed notch's four audio bars follow the music that is
//  actually playing. A Core Audio process tap (macOS 14.2+) reads the sound of
//  the player app only (the one MusicManager reports, plus its helper
//  processes), never mutes it, and never records or stores anything: each IO
//  block is reduced to four band energies on the IO thread and dropped.
//
//  When the tap can't give real audio (older macOS, permission denied, no audio
//  process for the player, e.g. a song in Safari) the bars keep the original
//  random animation, and Settings > Appearance says so.
//
//  See docs/archive/plans/music-visualizer-rhythm-plan.md.
//

import Accelerate
import AppKit
import Combine
import CoreAudio
import Foundation
import os
import SwiftUI

// MARK: - Band analysis (runs on the Core Audio IO thread)

/// Turns IO blocks into four band energies. `process` runs on the real-time IO
/// thread: it allocates nothing, takes no locks and logs nothing. Results are
/// plain aligned stores into `shared`; the main thread reads them at display
/// rate. A torn read across the four bands is harmless for a level meter.
final class MusicBandAnalyzer {
    static let fftSize = 1024
    static let log2n: vDSP_Length = 10
    static let bandCount = 4
    /// Band edges in Hz: 40-150, 150-500, 500-2000, 2000-8000.
    static let bandEdges: [Double] = [40, 150, 500, 2000, 8000]

    let sampleRate: Double
    /// [0..<4] band power (sum of FFT bin magnitudes squared), [4] block RMS.
    let shared: UnsafeMutablePointer<Float>
    /// Number of IO blocks processed so far.
    let blockCount: UnsafeMutablePointer<UInt64>

    private let ring: UnsafeMutablePointer<Float>
    private let writeIndex: UnsafeMutablePointer<Int>
    private let window: UnsafeMutablePointer<Float>
    private let windowed: UnsafeMutablePointer<Float>
    private let real: UnsafeMutablePointer<Float>
    private let imag: UnsafeMutablePointer<Float>
    private let split: UnsafeMutablePointer<DSPSplitComplex>
    private let mags: UnsafeMutablePointer<Float>
    private let bandLow: UnsafeMutablePointer<Int>
    private let bandHigh: UnsafeMutablePointer<Int>
    private let fftSetup: FFTSetup

    init?(sampleRate: Double) {
        guard sampleRate > 0, let setup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2)) else { return nil }
        let n = Self.fftSize
        _ = Self.buffersOffset // initialize the static here, not on the IO thread
        self.sampleRate = sampleRate
        fftSetup = setup
        shared = .allocate(capacity: Self.bandCount + 1)
        shared.initialize(repeating: 0, count: Self.bandCount + 1)
        blockCount = .allocate(capacity: 1)
        blockCount.initialize(to: 0)
        ring = .allocate(capacity: n)
        ring.initialize(repeating: 0, count: n)
        writeIndex = .allocate(capacity: 1)
        writeIndex.initialize(to: 0)
        window = .allocate(capacity: n)
        vDSP_hann_window(window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        windowed = .allocate(capacity: n)
        windowed.initialize(repeating: 0, count: n)
        real = .allocate(capacity: n / 2)
        real.initialize(repeating: 0, count: n / 2)
        imag = .allocate(capacity: n / 2)
        imag.initialize(repeating: 0, count: n / 2)
        split = .allocate(capacity: 1)
        split.initialize(to: DSPSplitComplex(realp: real, imagp: imag))
        mags = .allocate(capacity: n / 2)
        mags.initialize(repeating: 0, count: n / 2)
        bandLow = .allocate(capacity: Self.bandCount)
        bandHigh = .allocate(capacity: Self.bandCount)
        let binWidth = sampleRate / Double(n)
        let lastBin = n / 2 - 1
        for b in 0..<Self.bandCount {
            let low = max(1, min(lastBin, Int((Self.bandEdges[b] / binWidth).rounded(.up))))
            let high = max(low, min(lastBin, Int((Self.bandEdges[b + 1] / binWidth).rounded(.down))))
            bandLow[b] = low
            bandHigh[b] = high
        }
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
        shared.deallocate()
        blockCount.deallocate()
        ring.deallocate()
        writeIndex.deallocate()
        window.deallocate()
        windowed.deallocate()
        real.deallocate()
        imag.deallocate()
        split.deallocate()
        mags.deallocate()
        bandLow.deallocate()
        bandHigh.deallocate()
    }

    /// Bin ranges, for the debug log.
    var bandBins: [ClosedRange<Int>] {
        (0..<Self.bandCount).map { bandLow[$0]...bandHigh[$0] }
    }

    /// Real-time safe. Mixes the block to mono into the ring buffer, then runs
    /// a Hann-windowed 1024-point FFT over the latest 1024 samples.
    /// Only `while` loops and raw pointers: in unoptimized (Debug) builds a
    /// `for in 0..<n` loop goes through generic Range iteration, which
    /// allocates on this thread.
    func process(_ input: UnsafePointer<AudioBufferList>) {
        let n = Self.fftSize
        let mask = n - 1
        let bufferCount = Int(input.pointee.mNumberBuffers)
        guard bufferCount > 0 else { return }
        let buffers = UnsafeRawPointer(input)
            .advanced(by: Self.buffersOffset)
            .assumingMemoryBound(to: AudioBuffer.self)
        let floatSize = MemoryLayout<Float>.size

        var index = writeIndex.pointee
        var sumSquares: Float = 0
        var frames = 0
        if bufferCount == 1 {
            // Interleaved (or mono).
            guard let data = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return }
            let channels = max(1, Int(buffers[0].mNumberChannels))
            frames = Int(buffers[0].mDataByteSize) / (floatSize * channels)
            let scale = 1 / Float(channels)
            var f = 0
            while f < frames {
                var sample: Float = 0
                var c = 0
                while c < channels {
                    sample += data[f * channels + c]
                    c += 1
                }
                sample *= scale
                ring[index] = sample
                index = (index + 1) & mask
                sumSquares += sample * sample
                f += 1
            }
        } else {
            // Non-interleaved: one buffer per channel.
            frames = Int(buffers[0].mDataByteSize) / floatSize
            let scale = 1 / Float(bufferCount)
            var f = 0
            while f < frames {
                var sample: Float = 0
                var c = 0
                while c < bufferCount {
                    if let data = buffers[c].mData?.assumingMemoryBound(to: Float.self),
                       Int(buffers[c].mDataByteSize) / floatSize > f {
                        sample += data[f]
                    }
                    c += 1
                }
                sample *= scale
                ring[index] = sample
                index = (index + 1) & mask
                sumSquares += sample * sample
                f += 1
            }
        }
        guard frames > 0 else { return }
        writeIndex.pointee = index

        // Oldest sample is at `index`: unroll the ring into `windowed`, applying the window.
        let head = n - index
        vDSP_vmul(ring + index, 1, window, 1, windowed, 1, vDSP_Length(head))
        if index > 0 {
            vDSP_vmul(ring, 1, window + head, 1, windowed + head, 1, vDSP_Length(index))
        }
        UnsafeMutableRawPointer(windowed).withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { complex in
            vDSP_ctoz(complex, 2, split, 1, vDSP_Length(n / 2))
        }
        vDSP_fft_zrip(fftSetup, split, 1, Self.log2n, FFTDirection(kFFTDirection_Forward))
        vDSP_zvmags(split, 1, mags, 1, vDSP_Length(n / 2))

        var b = 0
        while b < Self.bandCount {
            var sum: Float = 0
            let low = bandLow[b]
            vDSP_sve(mags + low, 1, &sum, vDSP_Length(bandHigh[b] - low + 1))
            shared[b] = sum
            b += 1
        }
        shared[Self.bandCount] = (sumSquares / Float(frames)).squareRoot()
        blockCount.pointee &+= 1
    }

    /// Byte offset of `mBuffers` inside AudioBufferList (worked out once, not on the IO thread).
    private static let buffersOffset = MemoryLayout<AudioBufferList>.offset(of: \AudioBufferList.mBuffers) ?? 8
}

// MARK: - Process tap (Core Audio, on its own serial queue)

/// One audio process the tap can read from.
struct MusicAudioProcess: Equatable {
    let objectID: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let isRunningOutput: Bool
}

@available(macOS 14.2, *)
final class MusicAudioTap {
    enum Event {
        /// Tap running; `processes` are the audio processes being read.
        case started(MusicBandAnalyzer, processes: [MusicAudioProcess])
        /// The player has no audio process (e.g. a song in Safari: WebKit plays it).
        case noProcess(bundleID: String)
        case failed(String)
        case stopped
    }

    /// Called on the main queue.
    var onEvent: ((Event) -> Void)?

    private let queue = DispatchQueue(label: "kxisland.viz.tap", qos: .userInitiated)
    private var desiredBundleID: String?
    private var running: Running?
    private var lastReported: String?
    private var processListListener: AudioObjectPropertyListenerBlock?

    private struct Running {
        let bundleID: String
        let processIDs: [AudioObjectID]
        let tapID: AudioObjectID
        let aggregateID: AudioObjectID
        let procID: AudioDeviceIOProcID
        let analyzer: MusicBandAnalyzer
    }

    private static var logger: Logger { MusicRhythmController.logger }

    /// Read the audio of `bundleID` (and its helper processes). Safe to call
    /// repeatedly; rebuilds only when the player or its process set changes.
    func run(bundleID: String) {
        queue.async { [self] in
            desiredBundleID = bundleID
            installProcessListListener()
            reconcile(reason: "run")
        }
    }

    func halt() {
        queue.async { [self] in
            desiredBundleID = nil
            removeProcessListListener()
            if running != nil {
                teardown()
                report(.stopped, key: "stopped")
            }
            lastReported = nil
        }
    }

    // MARK: Queue-only

    private func reconcile(reason: String) {
        guard let bundleID = desiredBundleID else { return }
        let processes = Self.matchingProcesses(for: bundleID)
        let ids = processes.map(\.objectID)
        if let current = running, current.bundleID == bundleID, current.processIDs == ids {
            return
        }
        if running != nil {
            Self.logger.notice("viz: rebuild (\(reason, privacy: .public)) processes \(ids.count)")
            teardown()
        }
        guard !processes.isEmpty else {
            report(.noProcess(bundleID: bundleID), key: "noProcess \(bundleID)")
            return
        }
        do {
            running = try build(bundleID: bundleID, processes: processes)
            let list = processes.map { "\($0.bundleID)[\($0.pid)\($0.isRunningOutput ? ",out" : "")]" }.joined(separator: " ")
            Self.logger.notice("viz: tap started \(list, privacy: .public) rate=\(self.running?.analyzer.sampleRate ?? 0, privacy: .public)")
            lastReported = nil
            if let analyzer = running?.analyzer {
                report(.started(analyzer, processes: processes), key: nil)
            }
        } catch {
            let message = "\(error)"
            Self.logger.error("viz: tap failed \(message, privacy: .public)")
            report(.failed(message), key: "failed \(message)")
        }
    }

    /// Reports an event on the main queue; `key` suppresses repeats of the same outcome.
    private func report(_ event: Event, key: String?) {
        if let key {
            if key == lastReported { return }
            lastReported = key
        }
        DispatchQueue.main.async { [weak self] in self?.onEvent?(event) }
    }

    private struct TapError: Error, CustomStringConvertible {
        let step: String
        let status: OSStatus
        var description: String { "\(step) \(fourCC(status))" }
    }

    private func build(bundleID: String, processes: [MusicAudioProcess]) throws -> Running {
        let description = CATapDescription(stereoMixdownOfProcesses: processes.map(\.objectID))
        description.uuid = UUID()
        description.name = "kxisland music bars"
        description.isPrivate = true
        // Never take the sound away from the user.
        description.muteBehavior = .unmuted

        var tapID = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(description, &tapID)
        guard status == noErr else { throw TapError(step: "createTap", status: status) }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        status = AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &format)
        guard status == noErr else {
            Self.destroyTap(tapID)
            throw TapError(step: "tapFormat", status: status)
        }
        guard format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32,
              let analyzer = MusicBandAnalyzer(sampleRate: format.mSampleRate) else {
            Self.destroyTap(tapID)
            throw TapError(step: "unsupportedFormat flags=\(format.mFormatFlags) bits=\(format.mBitsPerChannel) rate=\(format.mSampleRate)", status: 0)
        }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "kxisland music bars",
            kAudioAggregateDeviceUIDKey: "kxisland.viz.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ],
            ],
        ]
        var aggregateID = AudioObjectID(kAudioObjectUnknown)
        status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID)
        guard status == noErr else {
            Self.destroyTap(tapID)
            throw TapError(step: "createAggregate", status: status)
        }

        var procID: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) { [analyzer] _, input, _, _, _ in
            analyzer.process(input)
        }
        guard status == noErr, let procID else {
            Self.destroyAggregate(aggregateID)
            Self.destroyTap(tapID)
            throw TapError(step: "createIOProc", status: status)
        }
        status = AudioDeviceStart(aggregateID, procID)
        guard status == noErr else {
            Self.destroyProc(procID, on: aggregateID)
            Self.destroyAggregate(aggregateID)
            Self.destroyTap(tapID)
            throw TapError(step: "deviceStart", status: status)
        }
        return Running(
            bundleID: bundleID,
            processIDs: processes.map(\.objectID),
            tapID: tapID,
            aggregateID: aggregateID,
            procID: procID,
            analyzer: analyzer
        )
    }

    /// Stops and destroys in reverse order; every step runs even if one fails.
    private func teardown() {
        guard let current = running else { return }
        running = nil
        let status = AudioDeviceStop(current.aggregateID, current.procID)
        if status != noErr { Self.logger.error("viz: deviceStop \(fourCC(status), privacy: .public)") }
        Self.destroyProc(current.procID, on: current.aggregateID)
        Self.destroyAggregate(current.aggregateID)
        Self.destroyTap(current.tapID)
        Self.logger.notice("viz: tap stopped")
    }

    private static func destroyProc(_ procID: AudioDeviceIOProcID, on device: AudioObjectID) {
        let status = AudioDeviceDestroyIOProcID(device, procID)
        if status != noErr { logger.error("viz: destroyIOProc \(fourCC(status), privacy: .public)") }
    }

    private static func destroyAggregate(_ device: AudioObjectID) {
        let status = AudioHardwareDestroyAggregateDevice(device)
        if status != noErr { logger.error("viz: destroyAggregate \(fourCC(status), privacy: .public)") }
    }

    private static func destroyTap(_ tap: AudioObjectID) {
        let status = AudioHardwareDestroyProcessTap(tap)
        if status != noErr { logger.error("viz: destroyTap \(fourCC(status), privacy: .public)") }
    }

    private static var processListAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyProcessObjectList,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    /// Rebuild when the player restarts or starts / stops a helper process.
    private func installProcessListListener() {
        guard processListListener == nil else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.reconcile(reason: "process list changed")
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &Self.processListAddress, queue, listener
        )
        if status == noErr {
            processListListener = listener
        } else {
            Self.logger.error("viz: process list listener \(fourCC(status), privacy: .public)")
        }
    }

    private func removeProcessListListener() {
        guard let listener = processListListener else { return }
        processListListener = nil
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &Self.processListAddress, queue, listener
        )
    }

    // MARK: Process list

    /// Every audio process whose bundle id is `bundleID` or starts with
    /// `bundleID + "."` (helpers, e.g. com.google.Chrome.helper).
    static func matchingProcesses(for bundleID: String) -> [MusicAudioProcess] {
        let prefix = bundleID + "."
        return allProcesses().filter { $0.bundleID == bundleID || $0.bundleID.hasPrefix(prefix) }
    }

    static func allProcesses() -> [MusicAudioProcess] {
        var address = processListAddress
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return ids.compactMap { id in
            guard let bundleID = readString(id, kAudioProcessPropertyBundleID), !bundleID.isEmpty else { return nil }
            let pid: pid_t = readValue(id, kAudioProcessPropertyPID) ?? -1
            guard pid != ownPID else { return nil }
            let output: UInt32 = readValue(id, kAudioProcessPropertyIsRunningOutput) ?? 0
            return MusicAudioProcess(objectID: id, pid: pid, bundleID: bundleID, isRunningOutput: output != 0)
        }
    }

    private static func readValue<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> T? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<T>.size)
        let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, value) == noErr else { return nil }
        return value.pointee
    }

    private static func readString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}

/// OSStatus as a four-character code when printable, else the number.
func fourCC(_ status: OSStatus) -> String {
    let bytes = withUnsafeBytes(of: UInt32(bitPattern: status).bigEndian) { Array($0) }
    if bytes.allSatisfy({ $0 >= 32 && $0 < 127 }) {
        return "'\(String(decoding: bytes, as: UTF8.self))'"
    }
    return "\(status)"
}

// MARK: - Controller (main thread)

/// What the bars are doing, for Settings and the debug log.
enum MusicRhythmStatus: Equatable {
    /// Nothing has played since launch.
    case idle
    case unsupported
    case connecting(app: String)
    case live(app: String)
    case silent(app: String)
    case noProcess(app: String)
    case failed(String)

    var followsMusic: Bool {
        if case .live = self { return true }
        return false
    }

    /// One line for Settings.
    var settingsText: String {
        switch self {
        case .idle:
            return L("Follows the music once something plays.")
        case .unsupported:
            return L("Random animation: needs macOS 14.2 or later.")
        case .connecting(let app):
            return String(format: L("Connecting to %@'s audio…"), app)
        case .live(let app):
            return String(format: L("Following the music from %@."), app)
        case .silent(let app):
            return String(format: L("Random animation: no sound received from %@. If you denied audio recording, allow kxisland in System Settings > Privacy & Security > Screen & System Audio Recording > System Audio Recording Only."), app)
        case .noProcess(let app):
            return String(format: L("Random animation: can't read %@'s audio (for example, music playing in a browser)."), app)
        case .failed(let message):
            return String(format: L("Random animation: audio capture failed (%@)."), message)
        }
    }

    var logText: String {
        switch self {
        case .idle: return "idle"
        case .unsupported: return "unsupported"
        case .connecting(let app): return "connecting \(app)"
        case .live(let app): return "live \(app)"
        case .silent(let app): return "silent \(app)"
        case .noProcess(let app): return "noProcess \(app)"
        case .failed(let message): return "failed \(message)"
        }
    }
}

/// Turns the tap on only while music plays and an audio-bar view (or the notch
/// buddy in headphones) is on screen, and feeds the bars real levels, or nil
/// (random animation) when there is no real audio.
@MainActor
final class MusicRhythmController: ObservableObject {
    static let shared = MusicRhythmController()
    nonisolated static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "kxisland", category: "ClaudeIsland")

    @Published private(set) var status: MusicRhythmStatus = .idle

    /// Seconds of silence (while "playing") before falling back to random bars.
    private static let silenceTimeout: TimeInterval = 3
    /// Grace period before stopping the tap after a pause, so a track change
    /// doesn't rebuild it.
    private static let stopDelay: TimeInterval = 1.5
    /// Bar refresh interval.
    static let tickInterval: TimeInterval = 1.0 / 30.0
    /// Between checks for sound while there is none (the bars are random then).
    private static let silentTickInterval: TimeInterval = 0.2
    /// Block RMS below this (about -80 dBFS) counts as silence.
    private static let silenceRMS: Float = 1e-4

    private let views = NSHashTable<AudioSpectrum>.weakObjects()
    /// The notch buddy dances to the beat: gets the power of each band, at every tick with sound.
    private var listener: (([Double]) -> Void)?
    private var cancellables: Set<AnyCancellable> = []
    private var started = false
    private var tapObject: AnyObject?
    private var stopWork: DispatchWorkItem?
    private var tapRunning = false

    // Live state
    private var analyzer: MusicBandAnalyzer?
    private var processes: [MusicAudioProcess] = []
    private var tickTimer: Timer?
    private var lastBlockCount: UInt64 = 0
    private var liveSince = Date.distantPast
    private var lastSound = Date.distantPast
    private var lastTick = Date()
    private var usingLiveLevels = false
    private var isSilent = false
    /// Lowest auto-gain reference, in the analyzer's band-power dB (a
    /// full-scale sine in one band is about +54).
    private static let peakFloor: Float = 0
    private var peaks = [Float](repeating: 0, count: MusicBandAnalyzer.bandCount)
    private var smoothed = [Float](repeating: 0, count: MusicBandAnalyzer.bandCount)
    private var lastRawDB = [Float](repeating: -120, count: MusicBandAnalyzer.bandCount)
    private var traceUntil = Date.distantPast
    private var lastTraceLog = Date.distantPast

    private init() {}

    // MARK: Views

    func attach(_ view: AudioSpectrum) {
        views.add(view)
        startIfNeeded()
        if usingLiveLevels { view.setLiveLevels(levelsForViews()) }
        reevaluate()
    }

    func detach(_ view: AudioSpectrum) {
        views.remove(view)
        view.setLiveLevels(nil)
        reevaluate()
    }

    func hear(_ listener: (([Double]) -> Void)?) {
        self.listener = listener
        startIfNeeded()
        reevaluate()
    }

    private func startIfNeeded() {
        guard !started else { return }
        started = true
        let music = MusicManager.shared
        // @Published fires before the property changes: receive(on:) defers
        // the read until it has.
        music.$isPlaying.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.reevaluate() }
        }.store(in: &cancellables)
        music.$bundleIdentifier.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.reevaluate() }
        }.store(in: &cancellables)
    }

    // MARK: Lifecycle

    private func reevaluate() {
        let music = MusicManager.shared
        let shouldRun = music.isPlaying && (views.count > 0 || listener != nil) && !debugHold
        guard shouldRun else {
            scheduleStop()
            return
        }
        stopWork?.cancel()
        stopWork = nil
        guard #available(macOS 14.2, *) else {
            setStatus(.unsupported)
            return
        }
        guard let bundleID = music.bundleIdentifier, !bundleID.isEmpty else {
            setStatus(.noProcess(app: L("this player")))
            return
        }
        let tap = tapObject as? MusicAudioTap ?? makeTap()
        if !tapRunning || currentBundleID != bundleID {
            // A fresh start or another player: wait for the tap's answer.
            currentBundleID = bundleID
            currentAppName = Self.appName(bundleID)
            setStatus(.connecting(app: currentAppName))
            Self.logger.notice("viz: on \(bundleID, privacy: .public)")
        }
        tapRunning = true
        tap.run(bundleID: bundleID)
    }

    private var currentBundleID: String?
    /// Debug only (`viz:hold:1`): keep the tap off so the random animation can be compared.
    private var debugHold = false
    private var currentAppName = ""

    @available(macOS 14.2, *)
    private func makeTap() -> MusicAudioTap {
        let tap = MusicAudioTap()
        tap.onEvent = { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        tapObject = tap
        return tap
    }

    private func scheduleStop() {
        guard tapRunning, stopWork == nil else {
            if !tapRunning { goRandom() }
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.stopWork = nil
            self.stopNow()
        }
        stopWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stopDelay, execute: work)
    }

    private func stopNow() {
        guard tapRunning else { return }
        tapRunning = false
        if #available(macOS 14.2, *), let tap = tapObject as? MusicAudioTap {
            tap.halt()
        }
        endLive()
        // The reasons for a random animation stay; these two are over.
        switch status {
        case .connecting, .live: setStatus(.idle)
        default: break
        }
        Self.logger.notice("viz: off (playing=\(MusicManager.shared.isPlaying, privacy: .public) views=\(self.views.count, privacy: .public))")
    }

    @available(macOS 14.2, *)
    private func handle(_ event: MusicAudioTap.Event) {
        guard tapRunning else { return }
        let app = currentAppName
        switch event {
        case .started(let analyzer, let processes):
            self.analyzer = analyzer
            self.processes = processes
            lastBlockCount = analyzer.blockCount.pointee
            liveSince = Date()
            lastSound = .distantPast
            lastTick = Date()
            isSilent = false
            if !status.followsMusic { setStatus(.connecting(app: app)) }
            startTicking()
        case .noProcess:
            endLive()
            setStatus(.noProcess(app: app))
        case .failed(let message):
            endLive()
            setStatus(.failed(message))
        case .stopped:
            endLive()
        }
    }

    private func endLive() {
        tickTimer?.invalidate()
        tickTimer = nil
        analyzer = nil
        processes = []
        goRandom()
    }

    private func goRandom() {
        guard usingLiveLevels else { return }
        usingLiveLevels = false
        for view in views.allObjects { view.setLiveLevels(nil) }
    }

    private func setStatus(_ new: MusicRhythmStatus) {
        guard new != status else { return }
        status = new
        Self.logger.notice("viz: status \(new.logText, privacy: .public)")
    }

    // MARK: Levels

    private func startTicking() {
        tickTimer?.invalidate()
        // 30 Hz, set directly (no animation): half the main-thread cost of 60 Hz;
        // the attack / release smoothing below keeps the motion even.
        let interval = isSilent ? Self.silentTickInterval : Self.tickInterval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = isSilent ? 0.05 : 0.005
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func setSilent(_ silent: Bool) {
        guard silent != isSilent else { return }
        isSilent = silent
        startTicking()
    }

    private func tick() {
        guard let analyzer else { return }
        let now = Date()
        // Capped against a stalled timer, but above the slow silent interval, so
        // the peaks still relax 4 dB/s between songs.
        let maxStep = isSilent ? Self.silentTickInterval * 1.5 : 0.1
        let dt = Float(min(maxStep, max(0.001, now.timeIntervalSince(lastTick))))
        lastTick = now

        let count = analyzer.blockCount.pointee
        let fresh = count != lastBlockCount
        lastBlockCount = count
        let rms = analyzer.shared[MusicBandAnalyzer.bandCount]
        if fresh && rms > Self.silenceRMS {
            lastSound = now
            listener?((0..<MusicBandAnalyzer.bandCount).map { Double(analyzer.shared[$0]) })
        }

        let app = currentAppName
        let hasSound = now.timeIntervalSince(lastSound) < Self.silenceTimeout
        if hasSound && !usingLiveLevels {
            usingLiveLevels = true
            setStatus(.live(app: app))
            setSilent(false)
        } else if !hasSound && now.timeIntervalSince(liveSince) >= Self.silenceTimeout {
            if usingLiveLevels || status != .silent(app: app) {
                Self.logger.notice("viz: silent for \(Self.silenceTimeout, privacy: .public)s (blocks=\(count, privacy: .public) rms=\(rms, privacy: .public))")
                goRandom()
                setStatus(.silent(app: app))
            }
            setSilent(true)
        }

        // Levels: dB → per-band rolling peak (auto gain) → 0...1 → attack / release.
        let range: Float = 18
        let attack = 1 - exp(-dt / 0.03)
        let release = 1 - exp(-dt / 0.2)
        for b in 0..<MusicBandAnalyzer.bandCount {
            let power = hasSound ? analyzer.shared[b] : 0
            let db = 10 * log10(power + 1e-12)
            lastRawDB[b] = db
            // Peak follows loud parts at once and relaxes 4 dB/s, never below
            // `peakFloor` (so near-silence isn't amplified into full bars).
            peaks[b] = max(db, max(Self.peakFloor, peaks[b] - 4 * dt))
            let target = min(1, max(0, (db - (peaks[b] - range)) / range))
            let coefficient = target > smoothed[b] ? attack : release
            smoothed[b] += (target - smoothed[b]) * coefficient
        }

        if usingLiveLevels {
            let levels = levelsForViews()
            for view in views.allObjects { view.setLiveLevels(levels) }
        }

        if now < traceUntil, now.timeIntervalSince(lastTraceLog) >= 0.2 {
            lastTraceLog = now
            let text = smoothed.map { String(format: "%.2f", $0) }.joined(separator: " ")
            let raw = lastRawDB.map { String(format: "%.0f", $0) }.joined(separator: " ")
            Self.logger.notice("viz: trace bars=\(text, privacy: .public) dB=\(raw, privacy: .public) rms=\(rms, privacy: .public) live=\(self.usingLiveLevels, privacy: .public)")
        }
    }

    /// Bar scales, 0.35 (the original minimum) ... 1.0.
    private func levelsForViews() -> [CGFloat] {
        smoothed.map { 0.35 + 0.65 * CGFloat($0) }
    }

    static func appName(_ bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID.isEmpty ? L("this player") : bundleID
    }

    // MARK: Debug

    func logState() {
        let bins = analyzer?.bandBins.map { "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ",") ?? "-"
        let procs = processes.map { "\($0.bundleID)[\($0.pid)\($0.isRunningOutput ? ",out" : "")]" }.joined(separator: " ")
        let text = smoothed.map { String(format: "%.2f", $0) }.joined(separator: " ")
        let raw = lastRawDB.map { String(format: "%.0f", $0) }.joined(separator: " ")
        Self.logger.notice("viz: state status=\(self.status.logText, privacy: .public) tap=\(self.tapRunning, privacy: .public) live=\(self.usingLiveLevels, privacy: .public) views=\(self.views.count, privacy: .public) player=\(self.currentBundleID ?? "-", privacy: .public) playing=\(MusicManager.shared.isPlaying, privacy: .public) rate=\(self.analyzer?.sampleRate ?? 0, privacy: .public) bins=\(bins, privacy: .public) processes=\(procs, privacy: .public) blocks=\(self.analyzer?.blockCount.pointee ?? 0, privacy: .public) bars=\(text, privacy: .public) dB=\(raw, privacy: .public)")
    }

    /// Logs the levels five times a second for `seconds`.
    func trace(seconds: TimeInterval) {
        traceUntil = Date().addingTimeInterval(seconds)
        Self.logger.notice("viz: trace for \(seconds, privacy: .public)s")
    }

    func setDebugHold(_ hold: Bool) {
        debugHold = hold
        Self.logger.notice("viz: hold \(hold, privacy: .public)")
        reevaluate()
    }

    /// Logs every audio process Core Audio knows about.
    func logProcesses() {
        guard #available(macOS 14.2, *) else { return }
        for process in MusicAudioTap.allProcesses() {
            Self.logger.notice("viz: process \(process.bundleID, privacy: .public) pid=\(process.pid, privacy: .public) object=\(process.objectID, privacy: .public) output=\(process.isRunningOutput, privacy: .public)")
        }
    }
}

// MARK: - Settings

/// Settings > Appearance: says whether the audio bars follow the music or fall
/// back to the random animation, and why.
struct MusicRhythmStatusRow: View {
    @ObservedObject private var controller = MusicRhythmController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: L("Audio bars"))
            Text(verbatim: controller.status.settingsText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if case .silent = controller.status {
                Button(L("Open Privacy Settings…")) {
                    // The "Screen & System Audio Recording" page; "System Audio
                    // Recording Only" is a section on it.
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
            }
        }
    }
}
