import AppKit
import ORE

/// Notch surface checks that need no GPU or audio. Creating the panel needs a screen, so this runs on a display-attached Mac.
func runNotchTests() -> Bool {
    var failures = 0
    func check(_ name: String, _ ok: Bool) {
        print(ok ? "PASS" : "FAIL", name)
        if !ok { failures += 1 }
    }
    let times = stride(from: 0.0, through: 5.0, by: 0.037).map { $0 }
    let levels: [Float] = [0, 0.3, 1]

    do {
        let counts = [0, 1, 5, 9]
        check("barHeights returns exactly count heights",
              counts.allSatisfy { c in times.allSatisfy { WaveformMath.barHeights(count: c, time: $0, level: 0.7).count == c } })
    }
    do {
        var ok = true
        for t in times { for l in levels {
            for h in WaveformMath.barHeights(count: 5, time: t, level: l) where h < 0.12 - 1e-6 || h > 1 + 1e-6 { ok = false }
        } }
        check("barHeights stays within 0...1 with the 0.12 floor", ok)
    }
    do {
        let zero = times.allSatisfy { t in WaveformMath.barHeights(count: 5, time: t, level: 0).allSatisfy { abs($0 - 0.12) < 1e-6 } }
        check("barHeights with level 0 gives all 0.12", zero)
    }
    do {
        var ok = true
        for t in times { for h in WaveformMath.dotPulse(count: 3, time: t) where h < 0.25 - 1e-6 || h > 1 + 1e-6 { ok = false } }
        check("dotPulse stays within 0.25...1", ok && WaveformMath.dotPulse(count: 3, time: 1).count == 3)
    }
    do {
        let e0 = WaveformMath.ease(0), e1 = WaveformMath.ease(1)
        check("ease is 0 at 0 and 1 at 1, clamped outside 0...1",
              e0 == 0 && e1 == 1 && WaveformMath.ease(-2) == 0 && WaveformMath.ease(3) == 1)
    }
    do {
        let samples = stride(from: 0.0, through: 1.0, by: 0.01).map { WaveformMath.ease($0) }
        let monotone = zip(samples, samples.dropFirst()).allSatisfy { $0 <= $1 }
        check("ease is monotone over 0...1", monotone)
    }
    do {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else {
            check("NotchSurface can be created and cycled without crashing (no screen)", false)
            return failures == 0
        }
        let surface = NotchSurface(screen: screen)
        surface.setState(.listening)
        surface.setLevel(0.6)
        surface.setState(.thinking)
        surface.setState(.speaking)
        surface.setState(.idle)
        surface.setState(.listening)
        surface.hide()
        surface.setState(.thinking)
        surface.hide()
        check("NotchSurface can be created and cycled without crashing", surface.state == .idle)
    }
    print(failures == 0 ? "all notch checks passed" : "\(failures) notch checks failed")
    return failures == 0
}
