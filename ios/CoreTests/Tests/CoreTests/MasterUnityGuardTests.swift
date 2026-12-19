import XCTest
@testable import Core

/// UNITY клиппера и лимитера и совместимость старых проектов.
final class MasterUnityGuardTests: XCTestCase {
    private let sr: Double = 48000
    private let n: Int = 256

    /// Синус 1 кГц амплитуды amp, блок b.
    private func fill(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ b: Int, _ amp: Double) {
        for i in 0..<n {
            let v = Float(amp * sin(2 * Double.pi * 1000 * Double(b * n + i) / sr))
            l[i] = v
            r[i] = v
        }
    }

    private func peak(_ p: UnsafeMutablePointer<Float>) -> Double {
        var m: Float = 0
        for i in 0..<n { m = max(m, abs(p[i])) }
        return Double(m)
    }

    /// Цепочка с синусом 0,5: выход до UNITY (метры) и после (слышимый звук); unity — MasterScope.clip или lim + 1.
    private func runChain(_ set: (UnsafeMutablePointer<Double>) -> Void, unity: Int) -> (meter: Double, heard: Double) {
        let chain = MasterChain(sampleRate: sr)
        chain.unity.store(unity)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let p = UnsafeMutablePointer<Double>.allocate(capacity: MasterChain.Index.count)
        defer { l.deallocate(); r.deallocate(); p.deallocate() }
        for (k, v) in MasterChain.defaults.enumerated() { p[k] = v }
        set(p)
        var meter: Double = 0, heard: Double = 0
        for k in 0..<400 {
            fill(l, r, k, 0.5)
            chain.process(left: l, right: r, frames: n, params: p)
            if k > 100 { meter = max(meter, peak(l)) }
            chain.applyUnity(l, r, n)
            if k > 100 { heard = max(heard, peak(l)) }
        }
        return (meter, heard)
    }

    /// UNITY (как Unity Gain в Pro-L 2): слышимый звук −INPUT dB, уровень для метров — прежний; без UNITY — без
    /// изменений; в BYPASS модуля — 0 dB.
    func testUnityAfterMeters() {
        let I = MasterChain.Index.self
        let lim = runChain({ $0[I.limGain] = 12 }, unity: MasterScope.lim + 1)
        XCTAssertEqual(20 * log10(lim.heard / lim.meter), -12, accuracy: 0.01)
        let clip = runChain({ $0[I.clipDrive] = 6 }, unity: MasterScope.clip + 1)
        XCTAssertEqual(20 * log10(clip.heard / clip.meter), -6, accuracy: 0.01)
        let off = runChain({ $0[I.limGain] = 12 }, unity: 0)
        XCTAssertEqual(off.heard, off.meter)
        XCTAssertEqual(lim.meter, off.meter, accuracy: 1e-9)
        let byp = runChain({ $0[I.limGain] = 12; $0[I.limBypass] = 1 }, unity: MasterScope.lim + 1)
        XCTAssertEqual(byp.heard, byp.meter)
    }

    func testOldGuardValueIsDiscarded() {
        var project = Project()
        project.master["lim.guard"] = 3
        project.master["lim.input"] = 12
        project.repair()
        XCTAssertNil(project.master["lim.guard"])
        XCTAssertEqual(project.master["lim.input"], 12)
        XCTAssertNil(Params.byId["lim.guard"])
        XCTAssertNil(MixTransition.blendMaster(["lim.guard": 3], [:], 0.4)["lim.guard"])
    }
}
