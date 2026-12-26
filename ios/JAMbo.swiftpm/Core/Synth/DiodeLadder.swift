import Foundation

/// Четырёхступенчатая лестница TPT с цепями разделительных конденсаторов TB-303.
/// https://timstinchcombe.co.uk/index.php?pge=diode2
/// Схема Лапласа: входное звено 1, общие выходные звенья 2–3,
/// звенья обратной связи 4–5. Связанная лестница соответствует §5.10 Завалишина.
final class DiodeLadder {
    // Звенья 1 и 5: сумма весовых ВЧ-звеньев s/(s+p).
    // Вес каждого — −P(−p)/(p * B'(−p)) из опубликованной дроби.
    private static let poles = SIMD4<Double>(97.5, 38.5, 4.45, 0)
    private static let inputWeights = SIMD4<Double>(
        -0.14342571425969278, 0.15993429403419698, 0.983491420225496, 0)
    private static let feedbackWeights = SIMD4<Double>(
        16.173092651117038, 2.5393165584011546, -0.012409209518195926, 0)

    private struct Channel {
        var s1 = 0.0, s2 = 0.0, s3 = 0.0, s4 = 0.0
        var cap2 = 0.0, cap3 = 0.0, cap4 = 0.0
        var inputCaps = SIMD4<Double>(repeating: 0)
        var feedbackCaps = SIMD4<Double>(repeating: 0)
        var makeup = 0.0
    }

    private let state: UnsafeMutablePointer<Channel>

    init(slots: Int) {
        state = .allocate(capacity: 2 * slots)
        state.initialize(repeating: Channel(), count: 2 * slots)
    }

    deinit { state.deallocate() }

    func reset(_ voice: Int) {
        (state + voice * 2).update(repeating: Channel(), count: 2)
    }

    // Относительно выходного каскада RC2. Частота — предыскажённая частота
    // прототипа; Resonance — квадрат нормализованного положения ручки.
    @inline(__always)
    static func outputMakeup(cutoff: Double, resonance: Double) -> Double {
        let c2 = cutoff * cutoff
        let cutoffGain = 2.15 * 722_500 * c2 / ((c2 + 10_000) * (c2 + 722_500))
        let resonanceGain = (2.95 * c2 / (c2 + 62_500)) * resonance * (2 - resonance)
        return 0.83 + cutoffGain + resonanceGain
    }

    func run(_ voice: Int, _ buf: UnsafeMutablePointer<Float>, _ count: Int, right: Bool = false,
             hz0: Double, hz1: Double, q0: Double, q1: Double, sr: Double, mix: Float, mixStep: Float) {
        let channel = state + voice * 2 + (right ? 1 : 0)
        var s1 = channel.pointee.s1, s2 = channel.pointee.s2
        var s3 = channel.pointee.s3, s4 = channel.pointee.s4
        var cap2 = channel.pointee.cap2, cap3 = channel.pointee.cap3, cap4 = channel.pointee.cap4
        var inputCaps = channel.pointee.inputCaps, feedbackCaps = channel.pointee.feedbackCaps
        let dt = 0.5 / sr
        let h = 1 / (1 + Self.poles * dt)
        let capStep = 2 * (1 - h)
        let inputFromState = h * Self.inputWeights
        let feedbackFromState = h * Self.feedbackWeights
        let inputDirect = inputFromState.sum()
        let feedbackDirect = feedbackFromState.sum()
        let h2 = 1 / (1 + 578.1 * dt)
        let h3 = 1 / (1 + 20.0 * dt)
        let h4 = 1 / (1 + 7.41 * dt)
        let step2 = 2 * (1 - h2), step3 = 2 * (1 - h3), step4 = 2 * (1 - h4)
        let feedbackFromCore = feedbackDirect * h4 * h3 * h2

        let r0 = min(1, max(0, (q0 - 0.7) / 18))
        let r1 = min(1, max(0, (q1 - 0.7) / 18))
        var resonance = r0 * r0
        let dr = (r1 * r1 - resonance) / Double(count)
        var g = 2.0.squareRoot() * tan(Double.pi * min(hz0 / sr, 0.45))
        let g1 = 2.0.squareRoot() * tan(Double.pi * min(hz1 / sr, 0.45))
        let dg = (g1 - g) / Double(count)

        // Запас до первого пересечения мнимой оси в модели Стинчкомба.
        // Частота аналогового прототипа следует преобразованию Тастина.
        let cutoffScale = sr / (Double.pi * 1.681792830507429)
        let drive = 0.7
        let outputGain = 1.06 * 1.2 / drive
        // Плавно добавляем усиление (~2,5 мс) и быстрее его снимаем (~0,15 мс),
        // чтобы при открытии среза не задерживать большой выходной множитель.
        let makeupRise = 1 / (1 + 0.0025 * sr)
        let makeupFall = 1 / (1 + 0.00015 * sr)
        var makeup = channel.pointee.makeup
        if makeup == 0 {
            makeup = Self.outputMakeup(cutoff: cutoffScale * g, resonance: resonance)
        }
        var w = Double(mix)
        let dw = Double(mixStep)
        var i = 0
        while i < count {
            g += dg
            resonance += dr
            let limit = min(1, 0.895 + 120 / (180 + cutoffScale * g))
            var k = min(resonance, limit)
            // Плавное колено ограничивает только верх петли. Остальные значения
            // сохраняют исходный коэффициент k, в том числе при высоком Cutoff.
            let width = min(0.025, 1 - limit)
            let overlap = width - abs(resonance - limit)
            if overlap > 0 {
                k -= 0.25 * overlap * (overlap / width)
            }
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
            let input = inputDirect * dry - (inputFromState * inputCaps).sum()
            let feedbackMemory = feedbackDirect * h4 * ((cap2 * h2 + cap3) * h3 + cap4)
                + (feedbackFromState * feedbackCaps).sum()
            let feedback = feedbackFromCore * (memory * a4 + b4) - feedbackMemory
            let x = drive * input - k * feedback
            let a = k * feedbackFromCore * a4 * a3 * a2 * a1
            // То же апериодическое насыщение: u = softClip(x − a*u).
            let mag = abs(x)
            let d = 1 + a + mag
            let diff = a - mag
            let u = 2 * x / (d + (diff * diff + 2 * (a + mag) + 1).squareRoot())
            let y1 = u * a1 + b1
            let y2 = y1 * a2 + b2
            let y3 = y2 * a3 + b3
            let y4 = y3 * a4 + b4
            s1 = 2 * y1 - s1
            s2 = 2 * y2 - s2
            s3 = 2 * y3 - s3
            s4 = 2 * y4 - s4
            let out2 = h2 * (y4 - cap2)
            let out3 = h3 * (out2 - cap3)
            let out4 = h4 * (out3 - cap4)
            cap2 += step2 * (y4 - cap2)
            cap3 += step3 * (out2 - cap3)
            cap4 += step4 * (out3 - cap4)
            inputCaps += capStep * (dry - inputCaps)
            feedbackCaps += capStep * (out4 - feedbackCaps)
            // Двигаем выходное усиление за интерполируемыми параметрами.
            let target = Self.outputMakeup(cutoff: cutoffScale * g, resonance: resonance)
            let change = target - makeup
            makeup += change * (change > 0 ? makeupRise : makeupFall)
            var wet = (outputGain * makeup) * out3
            // Мягкое колено только для пиков выше 0,85 FS при глубокой модуляции.
            // Вне петли, с единичным наклоном в точке входа и потолком 0,99 FS.
            let excess = abs(wet) - 0.85
            if excess > 0 {
                wet = (0.85 + 0.14 * excess / (0.14 + excess)) * (wet < 0 ? -1 : 1)
            }
            w += dw
            buf[i] = Float(dry + (wet - dry) * w)
            i += 1
        }
        let floor = 1e-20
        inputCaps.replace(with: 0, where: (inputCaps .<= floor) .& (inputCaps .>= -floor))
        feedbackCaps.replace(with: 0, where: (feedbackCaps .<= floor) .& (feedbackCaps .>= -floor))
        channel.pointee = Channel(s1: abs(s1) > floor ? s1 : 0, s2: abs(s2) > floor ? s2 : 0,
                                  s3: abs(s3) > floor ? s3 : 0, s4: abs(s4) > floor ? s4 : 0,
                                  cap2: abs(cap2) > floor ? cap2 : 0, cap3: abs(cap3) > floor ? cap3 : 0,
                                  cap4: abs(cap4) > floor ? cap4 : 0, inputCaps: inputCaps,
                                  feedbackCaps: feedbackCaps, makeup: makeup)
    }
}
