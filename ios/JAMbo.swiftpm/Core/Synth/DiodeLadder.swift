import Foundation

/// Связанная диодная лестница из четырёх RC-звеньев, метод TPT.
/// The Art of VA Filter Design, §5.10, уравнение (5.18).
/// Верхняя связь первой ступени имеет вес 1, последующие связи — 1/2. Замыкающая
/// петля включает насыщение; решение скалярного уравнения не требует итераций или задержки.
final class DiodeLadder {
    private let state: UnsafeMutablePointer<Double>

    init(slots: Int) {
        state = .allocate(capacity: 8 * slots)
        state.initialize(repeating: 0, count: 8 * slots)
    }

    deinit { state.deallocate() }

    func reset(_ voice: Int) {
        (state + voice * 8).update(repeating: 0, count: 8)
    }

    func run(_ voice: Int, _ buf: UnsafeMutablePointer<Float>, _ count: Int, right: Bool = false,
             hz0: Double, hz1: Double, q0: Double, q1: Double, sr: Double, mix: Float, mixStep: Float) {
        let st = state + voice * 8 + (right ? 4 : 0)
        var s1 = st[0], s2 = st[1], s3 = st[2], s4 = st[3]
        // При k = 17 аналоговая модель достигает самовозбуждения при Ω = 1/√2.
        // Оставляем запас устойчивости в малом сигнале.
        let r0 = min(1, max(0, (q0 - 0.7) / 18))
        let r1 = min(1, max(0, (q1 - 0.7) / 18))
        var k = 16.8 * r0 * r0
        let dk = (16.8 * r1 * r1 - k) / Double(count)
        var g = 1.4142135623730951 * tan(Double.pi * min(hz0 / sr, 0.45))
        let g1 = 1.4142135623730951 * tan(Double.pi * min(hz1 / sr, 0.45))
        let dg = (g1 - g) / Double(count)
        // Меньше сжатия при штатных уровнях генераторов, с прежней формой насыщения в петле.
        let drive = 0.7
        // Компенсируем входной множитель и часть потерь от обратной связи.
        // При нулевой частоте малосигнальное усиление равно (1,18 + 0,38·k) / (1 + k).
        let gain = 1.18 / drive
        let resonanceGain = 0.38 / drive
        var w = Double(mix)
        let dw = Double(mixStep)
        var i = 0
        while i < count {
            g += dg
            k += dk
            let half = 0.5 * g
            let pole = 1 + g
            // Обратная подстановка по лестнице: y_j = gain_j * y_(j-1) + memory_j.
            let inv4 = 1 / pole
            let a4 = half * inv4
            let b4 = s4 * inv4
            let inv3 = 1 / (pole - half * a4)
            let a3 = half * inv3
            let b3 = (s3 + half * b4) * inv3
            let inv2 = 1 / (pole - half * a3)
            let a2 = half * inv2
            let b2 = (s2 + half * b3) * inv2
            let inv1 = 1 / (pole - g * a2)
            let a1 = g * inv1
            let b1 = (s1 + g * b2) * inv1
            let memory = (b1 * a2 + b2) * a3 + b3
            let dry = Double(buf[i])
            let x = drive * dry - k * (memory * a4 + b4)
            let a = k * a4 * a3 * a2 * a1
            // u = softClip(x − a*u), softClip(z) = z / (1 + |z|).
            let mag = abs(x)
            let d = 1 + a + mag
            let u = 2 * x / (d + (d * d - 4 * a * mag).squareRoot())
            let y1 = u * a1 + b1
            let y2 = y1 * a2 + b2
            let y3 = y2 * a3 + b3
            let y4 = y3 * a4 + b4
            s1 = 2 * y1 - s1
            s2 = 2 * y2 - s2
            s3 = 2 * y3 - s3
            s4 = 2 * y4 - s4
            let wet = y4 * (gain + resonanceGain * k)
            w += dw
            buf[i] = Float(dry + (wet - dry) * w)
            i += 1
        }
        st[0] = abs(s1) > 1e-20 ? s1 : 0
        st[1] = abs(s2) > 1e-20 ? s2 : 0
        st[2] = abs(s3) > 1e-20 ? s3 : 0
        st[3] = abs(s4) > 1e-20 ? s4 : 0
    }
}
