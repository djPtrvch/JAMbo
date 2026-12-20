import Foundation

public struct WarpAnalysis: Equatable, Sendable {
    public let bpm: Double
    public let firstFrame: Double

    /// Согласованность атак по фазе четверти. Ищем один темп и одну фазу, не передвигая атаки.
    public static func detect(_ onsets: [Double], bpm manual: Double? = nil) -> WarpAnalysis? {
        let sr = AudioCore.sampleRate
        guard let first = onsets.first else { return nil }
        let times = onsets.prefix { $0 - first < 40 * sr }.map { ($0 - first) / sr }
        guard times.count >= 3, let duration = times.last, duration >= 0.65 else { return nil }
        if let manual, !(WarpMap.bpmMin...WarpMap.bpmMax).contains(manual) { return nil }

        func phase(_ bpm: Double) -> (strength: Double, angle: Double) {
            let step = bpm * (2 * Double.pi / 60)
            var x: Double = 0
            var y: Double = 0
            for t in times {
                x += cos(t * step)
                y += sin(t * step)
            }
            return (hypot(x, y) / Double(times.count), atan2(y, x))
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
