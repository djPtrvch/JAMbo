import Foundation
import Synchronization

// Скоп мастера: точки съёма осциллоскопа — после сатуратора, компрессора, клиппера и
// лимитера (моно (L + R)/2), и конечный выход мастера стерео для гониометра. Колбэк пишет
// в кольца только включённые точки (маска ставит интерфейс, пока скоп виден); интерфейс читает новые отсчёты.

public final class MasterScope: @unchecked Sendable {
    public static let sat = 0, comp = 1, clip = 2, lim = 3
    /// Бит гониометра в маске.
    public static let gonioBit = 1 << 4
    /// Точки осциллоскопа: SAT, COMP, CLIP, LIM.
    public let taps: [SpectrumTap] = [SpectrumTap(), SpectrumTap(), SpectrumTap(), SpectrumTap()]
    public let gonioL = SpectrumTap(capacity: 2 * TonalBalance.size)
    public let gonioR = SpectrumTap(capacity: 2 * TonalBalance.size)
    /// Конец опубликованного чистого стереоокна для TONAL BALANCE (0 — чистого окна ещё нет).
    private let cleanEnd = Atomic<Int>(0)
    public var tonalEnd: Int { cleanEnd.load(ordering: .acquiring) }
    private var cleanFrames = 0
    private var auditionTail = 0
    /// Биты 0…3 — точки осциллоскопа, gonioBit — гониометр; 0 — скоп выключен.
    public let mask = AtomicCounter()
    let t0: SpectrumTap, t1: SpectrumTap, t2: SpectrumTap, t3: SpectrumTap

    public init() {
        t0 = taps[0]; t1 = taps[1]; t2 = taps[2]; t3 = taps[3]
    }

    /// Колбэк: сигнал после модуля k (если точка включена).
    @inline(__always)
    func tap(_ k: Int, _ m: Int, _ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ n: Int) {
        if m & (1 << k) == 0 { return }
        let t: SpectrumTap = k == 0 ? t0 : (k == 1 ? t1 : (k == 2 ? t2 : t3))
        t.push(l, r, n)
    }

    /// Колбэк: конечный выход мастера (гониометр).
    @inline(__always)
    func gonio(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ n: Int, refFeedsMaster: Bool,
               warpPreview: Bool = false) {
        // Референс через мастер меняет состояние его фильтров и динамических модулей.
        if refFeedsMaster || warpPreview { auditionTail = Int(2 * AudioCore.sampleRate) }
        let clean = auditionTail == 0
        auditionTail = max(0, auditionTail - n)
        let enabled = mask.load() & MasterScope.gonioBit != 0
        if !enabled || !clean {
            cleanFrames = 0
            if tonalEnd != 0 { cleanEnd.store(0, ordering: .releasing) }
        }
        guard enabled else { return }
        gonioL.push(l, n)
        gonioR.push(r, n)
        if clean {
            cleanFrames = min(TonalBalance.size, cleanFrames + n)
            if cleanFrames == TonalBalance.size { cleanEnd.store(gonioR.framesWritten, ordering: .releasing) }
        }
    }
}
