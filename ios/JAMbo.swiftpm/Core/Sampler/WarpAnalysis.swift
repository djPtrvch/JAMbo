import Foundation

public struct WarpAnalysis: Equatable, Sendable {
    public let bpm: Double
    public let firstFrame: Double

    /// Вес атаки берётся из короткого окна сигнала. Восьмые хэта между долями не должны смещать сетку бочки.
    public static func detect(_ sample: SampleData, bpm manual: Double? = nil) -> WarpAnalysis? {
        let sr = AudioCore.sampleRate
        let onsets = sample.onsets
        guard onsets.count >= 3 else { return nil }
        let limit = onsets.at[0] + 40 * sr
        var frames: [Double] = []
        var weights: [Double] = []
        for index in 0..<onsets.count {
            let p = onsets.at[index]
            if p >= limit { break }
            frames.append(p)
            let end = min(Int(p) + 1200, sample.frames)
            var frame = Int(p)
            var slow: Float = 0
            var e: Float = 0
            while frame < end {
                let mono = (sample.left[frame] + sample.right[frame]) * 0.5
                slow += 0.025 * (mono - slow)
                e += mono * mono + 4 * slow * slow
                frame += 4
            }
            weights.append(Double(e.squareRoot()))
        }
        return detect(frames, bpm: manual, weights: weights)
    }

    /// Согласованность атак по фазе четверти. Ищем один темп и одну фазу, не передвигая атаки.
    static func detect(_ onsets: [Double], bpm manual: Double? = nil, weights: [Double]? = nil) -> WarpAnalysis? {
        let sr = AudioCore.sampleRate
        guard let first = onsets.first else { return nil }
        let times = onsets.prefix { $0 - first < 40 * sr }.map { ($0 - first) / sr }
        guard times.count >= 3, let duration = times.last, duration >= 0.65 else { return nil }
        if let manual, !(WarpMap.bpmMin...WarpMap.bpmMax).contains(manual) { return nil }

        let weight = weights.map { Array($0.prefix(times.count)) } ?? Array(repeating: 1, count: times.count)
        let total = weight.reduce(0, +)
        guard let peak = weight.max(), total > 0, total >= 2.5 * peak else { return nil }

        func phase(_ bpm: Double) -> (strength: Double, angle: Double) {
            let step = bpm * (2 * Double.pi / 60)
            var x: Double = 0
            var y: Double = 0
            for i in times.indices {
                let angle = times[i] * step
                x += weight[i] * cos(angle)
                y += weight[i] * sin(angle)
            }
            return (hypot(x, y) / total, atan2(y, x))
        }

        var tempo = manual ?? 120
        if manual == nil {
            var best = 0.0
            func search(_ range: ClosedRange<Double>, _ step: Double) {
                for b in stride(from: range.lowerBound, through: range.upperBound, by: step) {
                    let score = phase(b).strength - 0.04 * abs(log2(b / 120))
                    if score > best {
                        best = score
                        tempo = b
                    }
                }
            }
            search(75...180, 0.25)
            search((tempo - 0.25)...(tempo + 0.25), 0.01)
        }

        let (strength, angle) = phase(tempo)
        // У лупа с атакой в первом кадре детектор может увидеть только три следующие доли.
        let requiredStrength = times.count == 3 ? 0.95 : 0.65
        guard strength >= requiredStrength else { return nil }
        let perBeat = 60 * sr / tempo
        var downbeat = first + angle / (2 * Double.pi) * perBeat
        let startPhase = downbeat - (downbeat / perBeat).rounded() * perBeat
        if abs(startPhase) < 0.02 * sr {
            downbeat = 0
        } else if downbeat < 0 {
            downbeat += perBeat
        }
        return WarpAnalysis(bpm: tempo, firstFrame: max(0, downbeat))
    }
}
