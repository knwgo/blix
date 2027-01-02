import AppKit
import AVFoundation
import Foundation

/// Subtle, physically-inspired mechanical sound and trackpad haptic feedback for darkroom interactions.
/// Synthesizes short PCM transients in memory with zero external audio asset dependencies,
/// and automatically pauses its audio engine after brief idle periods.
@MainActor
final class BlixFeedback {
    static let shared = BlixFeedback()

    enum Event {
        /// Film advance / switching RAW frame or film stock
        case filmAdvance
        /// 5000K light table physical toggle switch
        case lightSwitch
        /// Optical loupe open/close or magnification detent
        case loupeClick
        /// Pick / reject / rating / 90-degree rotate subtle detent
        case stampMark
        /// Photo paper gently entering the developing tray
        case trayDip
        /// Gentle tray rocking / stop-bath fluid swish
        case trayAgitate
        /// Final fixed print edition stamp impression
        case editionStamp
        /// Ultra-quiet mechanical dial/slider detent click (~10ms)
        case dialDetent
        /// Mechanical film loading lever ratchet sequence (~180ms)
        case leverWind
        /// Two-stage light mechanical slide push + seated cue-drop click (~90ms)
        case slideDrop
        /// Two-stage film slide projector shutter-close, rail transport & gate-seat (~240ms)
        case projectorAdvance
        /// Crisp rate-limited mechanical ratchet tick for rapid hold-arrow browsing (~20ms)
        case filmAdvanceRatchet
        /// Two-stage mechanical focal-plane shutter release (~70ms)
        case shutterRelease
    }

    var soundEnabled: Bool = true {
        didSet {
            if !soundEnabled {
                stopEngineIfIdle(immediate: true)
            }
        }
    }

    var hapticsEnabled: Bool = true {
        didSet {
            if !hapticsEnabled {
                slideDropHapticWorkItem?.cancel()
                slideDropHapticWorkItem = nil
            }
        }
    }

    private let sampleRate: Double = 44_100
    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []
    private var nextPlayerIndex: Int = 0
    private var buffers: [Event: AVAudioPCMBuffer] = [:]
    private var idlePauseWorkItem: DispatchWorkItem?
    private var slideDropHapticWorkItem: DispatchWorkItem?
    private var lastTriggerTime: [Event: CFAbsoluteTime] = [:]

    private init() {}

    func play(_ event: Event) {
        switch event {
        case .dialDetent:
            dialDetent(velocity: 0)
            return
        case .leverWind:
            leverWind()
            return
        case .slideDrop:
            slideDrop()
            return
        case .projectorAdvance:
            projectorAdvance()
            return
        case .filmAdvanceRatchet:
            filmAdvanceRatchet()
            return
        case .shutterRelease:
            shutterRelease()
            return
        default:
            break
        }

        let now = CFAbsoluteTimeGetCurrent()
        let minInterval: CFAbsoluteTime = (event == .filmAdvance || event == .loupeClick) ? 0.055 : 0.035
        if let last = lastTriggerTime[event], now - last < minInterval {
            return
        }
        lastTriggerTime[event] = now

        if hapticsEnabled {
            performHaptic(for: event)
        }
        if soundEnabled {
            playSound(for: event, gain: 1.0)
        }
    }

    /// Ultra-quiet ~10ms crisp mechanical click ("嗒") + `.alignment` haptic.
    /// Rate-limited to <= 25/sec (40ms minimum spacing) with automatic gain attenuation
    /// for high drag velocity or rapid arrival cadence.
    func dialDetent(velocity: CGFloat = 0) {
        let now = CFAbsoluteTimeGetCurrent()
        let minInterval: CFAbsoluteTime = 0.040 // <= 25/sec hard ceiling
        let dt: CFAbsoluteTime
        if let last = lastTriggerTime[.dialDetent] {
            dt = now - last
            if dt < minInterval {
                return
            }
        } else {
            dt = 1.0
        }
        lastTriggerTime[.dialDetent] = now

        // Attenuate volume when scrubbing rapidly or passing high drag velocity
        let cadenceGain: Float
        if dt < 0.160 {
            let norm = Float((dt - minInterval) / (0.160 - minInterval))
            cadenceGain = 0.36 + 0.64 * max(0, min(1, norm))
        } else {
            cadenceGain = 1.0
        }

        let absVelocity = abs(Double(velocity))
        let velocityGain: Float
        if absVelocity > 80.0 {
            velocityGain = max(0.32, Float(1.0 / (1.0 + (absVelocity - 80.0) / 360.0)))
        } else {
            velocityGain = 1.0
        }

        let finalGain = max(0.24, min(1.0, cadenceGain * velocityGain))

        if hapticsEnabled {
            performHaptic(for: .dialDetent)
        }
        if soundEnabled {
            playSound(for: .dialDetent, gain: finalGain)
        }
    }

    /// ~180ms sequence of 4 crisp mechanical ratchet ticks + `.levelChange` haptic (film loading).
    func leverWind() {
        let now = CFAbsoluteTimeGetCurrent()
        if let last = lastTriggerTime[.leverWind], now - last < 0.085 {
            return
        }
        lastTriggerTime[.leverWind] = now

        if hapticsEnabled {
            performHaptic(for: .leverWind)
        }
        if soundEnabled {
            playSound(for: .leverWind, gain: 1.0)
        }
    }

    /// ~90ms two-stage light mechanical slide push + seated landing click ("咔—嗒").
    /// Fires `.alignment` haptic at landing time (~46ms) for carousel single-step and tweezers cue-drop.
    func slideDrop() {
        let now = CFAbsoluteTimeGetCurrent()
        if let last = lastTriggerTime[.slideDrop], now - last < 0.045 {
            return
        }
        lastTriggerTime[.slideDrop] = now

        slideDropHapticWorkItem?.cancel()
        slideDropHapticWorkItem = nil

        if soundEnabled {
            playSound(for: .slideDrop, gain: 1.0)
        }
        if hapticsEnabled {
            let item = DispatchWorkItem { [weak self] in
                Task { @MainActor in
                    guard let self, self.hapticsEnabled else { return }
                    self.performHaptic(for: .slideDrop)
                }
            }
            slideDropHapticWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.046, execute: item)
        }
    }

    /// ~240ms physical film slide projector cycle: shutter-close latch ("咔") -> whisper-quiet
    /// slide-carrier rail transport -> grounded mechanical gate-seat stop ("嗒") synced at ~175ms.
    func projectorAdvance() {
        let now = CFAbsoluteTimeGetCurrent()
        if let last = lastTriggerTime[.projectorAdvance], now - last < 0.055 {
            return
        }
        lastTriggerTime[.projectorAdvance] = now

        slideDropHapticWorkItem?.cancel()
        slideDropHapticWorkItem = nil

        if soundEnabled {
            playSound(for: .projectorAdvance, gain: 1.0)
        }
        if hapticsEnabled {
            let item = DispatchWorkItem { [weak self] in
                Task { @MainActor in
                    guard let self, self.hapticsEnabled else { return }
                    self.performHaptic(for: .projectorAdvance)
                }
            }
            slideDropHapticWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + BlixMotion.projectorGateSeatDelay, execute: item)
        }
    }

    /// Rate-limited crisp mechanical ratchet tick ("嗒嗒") for rapid hold-arrow browsing.
    /// Hard-capped to <= 18/sec (55ms min spacing) with cadence gain attenuation so rapid browsing never clips/stacks.
    func filmAdvanceRatchet() {
        let now = CFAbsoluteTimeGetCurrent()
        let minInterval: CFAbsoluteTime = 0.055 // <= 18/sec hard ceiling
        let dt: CFAbsoluteTime
        if let last = lastTriggerTime[.filmAdvanceRatchet] {
            dt = now - last
            if dt < minInterval {
                return
            }
        } else {
            dt = 1.0
        }
        lastTriggerTime[.filmAdvanceRatchet] = now

        // Cancel any pending slide-drop landing haptic when rapid browse takes over
        slideDropHapticWorkItem?.cancel()
        slideDropHapticWorkItem = nil

        let cadenceGain: Float
        if dt < 0.140 {
            let norm = Float((dt - minInterval) / (0.140 - minInterval))
            cadenceGain = 0.56 + 0.34 * max(0, min(1, norm))
        } else {
            cadenceGain = 0.90
        }

        if hapticsEnabled {
            performHaptic(for: .filmAdvanceRatchet)
        }
        if soundEnabled {
            playSound(for: .filmAdvanceRatchet, gain: cadenceGain)
        }
    }

    /// ~70ms two-stage mechanical focal-plane "ka-cha" ("咔—嚓") + `.generic` haptic (Print / 冲印).
    func shutterRelease() {
        let now = CFAbsoluteTimeGetCurrent()
        if let last = lastTriggerTime[.shutterRelease], now - last < 0.060 {
            return
        }
        lastTriggerTime[.shutterRelease] = now

        if hapticsEnabled {
            performHaptic(for: .shutterRelease)
        }
        if soundEnabled {
            playSound(for: .shutterRelease, gain: 1.0)
        }
    }

    // MARK: - Haptics

    private func performHaptic(for event: Event) {
        let pattern: NSHapticFeedbackManager.FeedbackPattern
        switch event {
        case .filmAdvance, .loupeClick, .dialDetent, .slideDrop, .projectorAdvance, .filmAdvanceRatchet:
            pattern = .alignment
        case .lightSwitch, .editionStamp, .leverWind:
            pattern = .levelChange
        case .stampMark, .trayDip, .trayAgitate, .shutterRelease:
            pattern = .generic
        }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    // MARK: - Audio Playback

    private func playSound(for event: Event, gain: Float) {
        guard ensureEngineReady(), !players.isEmpty else { return }
        guard let buffer = buffer(for: event) else { return }

        let player = players[nextPlayerIndex % players.count]
        nextPlayerIndex += 1

        if player.isPlaying {
            player.stop()
        }
        player.volume = max(0.0, min(1.0, gain))
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        player.play()
        scheduleIdlePause()
    }

    private func ensureEngineReady() -> Bool {
        if let engine = engine {
            if !engine.isRunning {
                do {
                    try engine.start()
                } catch {
                    return false
                }
            }
            return true
        }

        let newEngine = AVAudioEngine()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            return false
        }

        let playerPool = [AVAudioPlayerNode(), AVAudioPlayerNode(), AVAudioPlayerNode()]
        for node in playerPool {
            newEngine.attach(node)
            newEngine.connect(node, to: newEngine.mainMixerNode, format: format)
        }
        newEngine.mainMixerNode.outputVolume = 0.85

        do {
            try newEngine.start()
            self.engine = newEngine
            self.players = playerPool
            return true
        } catch {
            return false
        }
    }

    private func scheduleIdlePause() {
        idlePauseWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.stopEngineIfIdle(immediate: false)
            }
        }
        idlePauseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: item)
    }

    private func stopEngineIfIdle(immediate: Bool) {
        idlePauseWorkItem?.cancel()
        idlePauseWorkItem = nil
        if immediate {
            players.forEach { $0.stop() }
        }
        if let engine = engine, engine.isRunning {
            engine.pause()
        }
    }

    // MARK: - Procedural Mechanical Sound Synthesis

    private func buffer(for event: Event) -> AVAudioPCMBuffer? {
        if let cached = buffers[event] { return cached }
        let synthesized = synthesizeBuffer(for: event)
        buffers[event] = synthesized
        return synthesized
    }

    private func synthesizeBuffer(for event: Event) -> AVAudioPCMBuffer? {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            return nil
        }

        let duration: Double
        switch event {
        case .filmAdvance: duration = 0.032
        case .lightSwitch: duration = 0.044
        case .loupeClick: duration = 0.024
        case .stampMark: duration = 0.026
        case .trayDip: duration = 0.220
        case .trayAgitate: duration = 0.280
        case .editionStamp: duration = 0.082
        case .dialDetent: duration = 0.010
        case .leverWind: duration = 0.180
        case .slideDrop: duration = 0.092
        case .projectorAdvance: duration = 0.365
        case .filmAdvanceRatchet: duration = 0.020
        case .shutterRelease: duration = 0.072
        }

        let frameCount = AVAudioFrameCount(duration * sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return nil
        }
        buffer.frameLength = frameCount
        guard let dst = buffer.floatChannelData?[0] else { return nil }

        var rng: UInt64 = {
            switch event {
            case .filmAdvance: return 0x44A1_91F3
            case .lightSwitch: return 0x882C_31B7
            case .loupeClick: return 0x1F5E_A209
            case .stampMark: return 0x7B3D_44C1
            case .trayDip: return 0x9C01_E855
            case .trayAgitate: return 0x3E7B_C211
            case .editionStamp: return 0x5A2F_77D3
            case .dialDetent: return 0x2A9F_6C41
            case .leverWind: return 0x6E4D_B907
            case .slideDrop: return 0x4C81_E2D9
            case .projectorAdvance: return 0x7A3E_B519
            case .filmAdvanceRatchet: return 0x91B3_5F2D
            case .shutterRelease: return 0xD17C_38A5
            }
        }()

        @inline(__always)
        func nextNoise() -> Float {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let u = Double((rng >> 33) & 0x7FFFFFFF) / Double(0x7FFFFFFF)
            return Float(u * 2.0 - 1.0)
        }

        var lp1: Float = 0
        var lp2: Float = 0
        var phase1: Double = 0
        var phase2: Double = 0
        let invSR = 1.0 / sampleRate
        let twoPi = 2.0 * Double.pi

        for i in 0..<Int(frameCount) {
            let t = Double(i) * invSR
            let progress = t / duration
            var sample: Float = 0

            switch event {
            case .filmAdvance:
                // Warm damped mechanical ratchet detent (like a Leica film advance / dial click)
                let env = exp(-t * 165.0)
                let freq = 250.0 - 120.0 * min(1.0, t / 0.015)
                phase1 += twoPi * freq * invSR
                let body = Float(sin(phase1)) * Float(env) * 0.55

                let rawN = nextNoise()
                lp1 += 0.24 * (rawN - lp1)
                let friction = lp1 * Float(exp(-t * 240.0)) * 0.45
                sample = (body + friction) * 0.22

            case .lightSwitch:
                // Crisp two-stage physical lightbox toggle switch
                let preClick = Float(exp(-t * 620.0)) * Float(sin(twoPi * 960.0 * t)) * 0.28
                let t2 = max(0.0, t - 0.010)
                let active2: Float = t >= 0.010 ? 1.0 : 0.0
                let env2 = Float(exp(-t2 * 210.0)) * active2
                let body = (Float(sin(twoPi * 410.0 * t2)) * 0.65 + Float(sin(twoPi * 1680.0 * t2)) * 0.35) * env2
                let rawN = nextNoise()
                lp1 += 0.38 * (rawN - lp1)
                let snap = lp1 * Float(exp(-t2 * 390.0)) * active2 * 0.40
                sample = (preClick + body + snap) * 0.26

            case .loupeClick:
                // Precision aperture-ring ball-bearing detent
                let envHigh = Float(exp(-t * 360.0))
                let envLow = Float(exp(-t * 200.0))
                let metallic = (Float(sin(twoPi * 1380.0 * t)) * 0.55 + Float(sin(twoPi * 2850.0 * t)) * 0.25) * envHigh
                let housing = Float(sin(twoPi * 320.0 * t)) * envLow * 0.38
                sample = (metallic + housing) * 0.20

            case .stampMark:
                // Soft rubber/wood confirmation tap
                let env = Float(exp(-t * 210.0))
                let freq = 330.0 - 140.0 * min(1.0, t / 0.014)
                phase1 += twoPi * freq * invSR
                sample = Float(sin(phase1)) * env * 0.20

            case .trayDip:
                // Subtle low-passed fluid swish as print paper enters the developer bath
                let attack = min(1.0, t / 0.045)
                let decay = exp(-max(0.0, t - 0.035) * 13.5)
                let env = Float(attack * decay)
                let rawN = nextNoise()
                let alpha = Float(0.085 - 0.045 * progress)
                lp1 += alpha * (rawN - lp1)
                lp2 += (alpha * 0.85) * (lp1 - lp2)
                sample = lp2 * env * 0.28

            case .trayAgitate:
                // Very gentle rocking liquid wash during stop/fix bath
                let wave = sin(progress * Double.pi)
                let swell = 0.65 + 0.35 * sin(progress * Double.pi * 2.0)
                let env = Float(wave * wave * swell)
                let rawN = nextNoise()
                let alpha = Float(0.060 + 0.025 * sin(progress * Double.pi))
                lp1 += alpha * (rawN - lp1)
                lp2 += (alpha * 0.80) * (lp1 - lp2)
                sample = lp2 * env * 0.22

            case .editionStamp:
                // Grounded darkroom rubber stamp thud on fiber paper
                let envLow = Float(exp(-t * 58.0))
                let freq = 162.0 - 82.0 * min(1.0, t / 0.032)
                phase1 += twoPi * freq * invSR
                phase2 += twoPi * (freq * 2.02) * invSR
                let thud = (Float(sin(phase1)) * 0.78 + Float(sin(phase2)) * 0.22) * envLow
                let rawN = nextNoise()
                lp1 += 0.16 * (rawN - lp1)
                let paperTouch = lp1 * Float(exp(-t * 240.0)) * 0.32
                sample = (thud + paperTouch) * 0.30

            case .dialDetent:
                // ~10ms ultra-quiet precision ball-bearing dial detent ("嗒")
                let attack = Float(min(1.0, t / 0.00045))
                let envTick = Float(exp(-t * 720.0)) * attack
                let envBody = Float(exp(-t * 420.0)) * attack
                let clickTone = (Float(sin(twoPi * 2180.0 * t)) * 0.58 + Float(sin(twoPi * 4120.0 * t)) * 0.22) * envTick
                let housing = Float(sin(twoPi * 520.0 * t)) * envBody * 0.34
                let rawN = nextNoise()
                lp1 += 0.42 * (rawN - lp1)
                let transient = (rawN - lp1) * Float(exp(-t * 1150.0)) * 0.28
                sample = (clickTone + housing + transient) * 0.11

            case .leverWind:
                // ~180ms 4-tooth mechanical film-advance ratchet sequence
                let pawlTimes: [Double] = [0.000, 0.042, 0.086, 0.132]
                let pawlGains: [Float] = [0.78, 0.92, 1.00, 0.86]
                var acc: Float = 0
                let rawN = nextNoise()
                lp1 += 0.34 * (rawN - lp1)
                let crispNoise = rawN - lp1

                for idx in 0..<pawlTimes.count {
                    let dt = t - pawlTimes[idx]
                    if dt >= 0 && dt < 0.045 {
                        let toothPitch = 1.0 + Double(idx) * 0.045
                        let envFast = Float(exp(-dt * 440.0))
                        let envMed = Float(exp(-dt * 195.0))
                        let pawl = (Float(sin(twoPi * 1720.0 * toothPitch * dt)) * 0.52
                                    + Float(sin(twoPi * 3340.0 * toothPitch * dt)) * 0.22) * envFast
                        let brassBody = Float(sin(twoPi * 305.0 * dt)) * envMed * 0.42
                        let ratchetSnap = crispNoise * Float(exp(-dt * 620.0)) * 0.36
                        acc += (pawl + brassBody + ratchetSnap) * pawlGains[idx]
                    }
                }
                // Subtle mechanical spring settle at end of wind stroke
                let gearBed = lp1 * Float(sin(progress * Double.pi)) * 0.06
                sample = (acc + gearBed) * 0.20

            case .slideDrop:
                // ~92ms two-stage light mechanical slide push ("咔") + damped cue-lever landing ("嗒")
                let rawN = nextNoise()
                lp1 += 0.28 * (rawN - lp1)
                lp2 += 0.12 * (rawN - lp2)
                let hiNoise = rawN - lp1

                // Stage 1 ("咔", t = 0ms): light carousel slide push / gate lift release
                let attack1 = Float(min(1.0, t / 0.0007))
                let env1Fast = Float(exp(-t * 480.0)) * attack1
                let env1Body = Float(exp(-t * 230.0)) * attack1
                let pushClick = (Float(sin(twoPi * 1360.0 * t)) * 0.44
                                 + Float(sin(twoPi * 2680.0 * t)) * 0.20) * env1Fast
                let pushBody = Float(sin(twoPi * 350.0 * t)) * env1Body * 0.36
                let pushSnap = hiNoise * Float(exp(-t * 680.0)) * 0.26

                // Whisper-quiet damped slide-rail glide between push and drop (14..44ms)
                let glideGate: Float = (t >= 0.014 && t <= 0.044)
                    ? Float(sin(((t - 0.014) / 0.030) * Double.pi))
                    : 0.0
                let railGlide = lp2 * glideGate * 0.08

                // Stage 2 ("嗒", t = 46ms): damped cue-lever landing seat in gate
                let t2 = t - 0.046
                var landStage: Float = 0
                if t2 >= 0 {
                    let attack2 = Float(min(1.0, t2 / 0.0008))
                    let env2Fast = Float(exp(-t2 * 380.0)) * attack2
                    let env2Body = Float(exp(-t2 * 155.0)) * attack2
                    let seatFreq = 380.0 - 120.0 * min(1.0, t2 / 0.018)
                    phase1 += twoPi * seatFreq * invSR
                    let seatBody = Float(sin(phase1)) * env2Body * 0.56
                    let seatTap = (Float(sin(twoPi * 1140.0 * t2)) * 0.36
                                   + Float(sin(twoPi * 2240.0 * t2)) * 0.14) * env2Fast
                    let seatTouch = (lp1 * 0.24 + hiNoise * 0.18) * Float(exp(-t2 * 440.0))
                    landStage = (seatBody + seatTap + seatTouch) * 0.95
                }

                sample = (pushClick + pushBody + pushSnap + railGlide + landStage) * 0.19

            case .projectorAdvance:
                // ~365ms Leica Pradovit / Carousel slide projector transport cycle:
                // 0ms: ejector arm release as outgoing slide shoots out ("咔")
                // 20..295ms: damped slide-carrier track transport glide ("唰—")
                // 305ms: incoming slide seats solidly against the center gate stop ("嗒")
                let rawN = nextNoise()
                lp1 += 0.24 * (rawN - lp1)
                lp2 += 0.085 * (rawN - lp2)
                let hiNoise = rawN - lp1

                // Stage 1 (t = 0ms): mechanical ejector latch & chassis impulse
                let att1 = Float(min(1.0, t / 0.0008))
                let env1Fast = Float(exp(-t * 420.0)) * att1
                let env1Body = Float(exp(-t * 175.0)) * att1
                let latchClick = (Float(sin(twoPi * 1240.0 * t)) * 0.42
                                  + Float(sin(twoPi * 2460.0 * t)) * 0.18) * env1Fast
                let chassis1 = Float(sin(twoPi * 245.0 * t)) * env1Body * 0.48
                let bladeSnap = hiNoise * Float(exp(-t * 580.0)) * 0.24

                // Stage 2 (20..295ms): whisper-quiet two-stroke slide mount transport along projector rail
                let railEnv: Float = (t >= 0.020 && t <= 0.295)
                    ? Float(sin(((t - 0.020) / 0.275) * Double.pi))
                    : 0.0
                let railSwell = railEnv * (0.65 + 0.35 * Float(sin(((t - 0.020) / 0.275) * Double.pi * 2.0)))
                let railTrack = lp2 * railSwell * 0.15

                // Stage 3 (t = 305ms): grounded mechanical gate-stop seat
                let t2 = t - 0.305
                var gateSeat: Float = 0
                if t2 >= 0 {
                    let att2 = Float(min(1.0, t2 / 0.0009))
                    let env2Fast = Float(exp(-t2 * 360.0)) * att2
                    let env2Body = Float(exp(-t2 * 130.0)) * att2
                    let stopFreq = 315.0 - 135.0 * min(1.0, t2 / 0.022)
                    phase1 += twoPi * stopFreq * invSR
                    let stopThud = Float(sin(phase1)) * env2Body * 0.62
                    let gateDetent = (Float(sin(twoPi * 1080.0 * t2)) * 0.36
                                      + Float(sin(twoPi * 2140.0 * t2)) * 0.15) * env2Fast
                    let mountContact = (lp1 * 0.28 + hiNoise * 0.16) * Float(exp(-t2 * 390.0))
                    gateSeat = (stopThud + gateDetent + mountContact) * 0.96
                }

                sample = (latchClick + chassis1 + bladeSnap + railTrack + gateSeat) * 0.19

            case .filmAdvanceRatchet:
                // ~20ms crisp single mechanical ratchet tooth ("嗒") for rapid hold-arrow browsing
                let attack = Float(min(1.0, t / 0.0005))
                let envFast = Float(exp(-t * 520.0)) * attack
                let envBody = Float(exp(-t * 250.0)) * attack
                let tooth = (Float(sin(twoPi * 1680.0 * t)) * 0.48
                             + Float(sin(twoPi * 3260.0 * t)) * 0.20) * envFast
                let brassBody = Float(sin(twoPi * 310.0 * t)) * envBody * 0.42
                let rawN = nextNoise()
                lp1 += 0.34 * (rawN - lp1)
                let snap = (rawN - lp1) * Float(exp(-t * 720.0)) * 0.30
                sample = (tooth + brassBody + snap) * 0.16

            case .shutterRelease:
                // ~72ms two-stage focal-plane shutter release ("咔—嚓")
                let rawN = nextNoise()
                lp1 += 0.32 * (rawN - lp1)
                lp2 += 0.14 * (rawN - lp2)
                let hiNoise = rawN - lp1

                // Stage 1 ("咔", t = 0ms): opening curtain latch & chassis impulse
                let env1Fast = Float(exp(-t * 520.0))
                let env1Body = Float(exp(-t * 170.0))
                let latch1 = (Float(sin(twoPi * 1440.0 * t)) * 0.50
                              + Float(sin(twoPi * 2960.0 * t)) * 0.25) * env1Fast
                let body1 = Float(sin(twoPi * 235.0 * t)) * env1Body * 0.52
                let snap1 = hiNoise * Float(exp(-t * 680.0)) * 0.42

                // Curtain transit micro-swish between stage 1 and stage 2 (10..30ms)
                let curtainGate: Float = (t >= 0.008 && t <= 0.032)
                    ? Float(sin(((t - 0.008) / 0.024) * Double.pi))
                    : 0.0
                let curtainSwish = lp1 * curtainGate * 0.16

                // Stage 2 ("嚓", t = 28ms): closing curtain mechanical stop
                let t2 = t - 0.028
                var stage2: Float = 0
                if t2 >= 0 {
                    let env2Fast = Float(exp(-t2 * 410.0))
                    let env2Body = Float(exp(-t2 * 135.0))
                    let stopClick = (Float(sin(twoPi * 1180.0 * t2)) * 0.48
                                     + Float(sin(twoPi * 2420.0 * t2)) * 0.24) * env2Fast
                    let stopThud = Float(sin(twoPi * 190.0 * t2)) * env2Body * 0.62
                    let stopSnap = (hiNoise * 0.35 + lp2 * 0.25) * Float(exp(-t2 * 520.0))
                    stage2 = (stopClick + stopThud + stopSnap) * 0.92
                }

                sample = (latch1 + body1 + snap1 + curtainSwish + stage2) * 0.28
            }

            // Smooth 2ms tail fade-out to guarantee zero boundary clicks
            let tailFade: Float = progress > 0.90 ? Float((1.0 - progress) / 0.10) : 1.0
            dst[i] = max(-0.95, min(0.95, sample * tailFade))
        }

        return buffer
    }
}
