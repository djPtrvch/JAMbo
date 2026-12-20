import Foundation

// Огибающая приглушения e (0…1), одна на проект. Громкость дорожки = 1 − amount·e.
// Триги привязаны к кадрам. Flush отменяет будущие триги, активная огибающая досчитывается.
enum DuckShape {
    static let minAttack = 5.0, maxAttack = 100.0
    static let minRelease = 10.0, maxRelease = 1000.0
    static let edge = 0.2

    static func attackMs(_ value: Double) -> Double {
        min(maxAttack, max(minAttack, value.isFinite ? value : minAttack))
    }

    static func releaseMs(_ value: Double) -> Double {
        min(maxRelease, max(minRelease, value.isFinite ? value : minRelease))
    }

    static func curve(_ value: Double) -> Double {
        min(100, max(0, value.isFinite ? value : 50))
    }

    static func exponent(_ value: Double) -> Double {
        2 * pow(4, (50 - curve(value)) / 50)
    }

    static func attack(_ u: Double) -> Double {
        u * u * (3 - 2 * u)
    }

    // На краях меняем ход времени. В точке стыка значение и наклон совпадают
    // с линейным ходом, а кубический хвост даёт нулевой наклон даже при q = 0,5.
    static func easedEdge(_ t: Double) -> Double {
        edge * t * t * t * (6 + t * (-8 + 3 * t))
    }

    static func remaining(_ u: Double) -> Double {
        if u < edge { return 1 - easedEdge(u / edge) }
        let tail = 1 - u
        return tail < edge ? easedEdge(tail / edge) : tail
    }

    static func release(_ u: Double, _ q: Double) -> Double {
        pow(remaining(u), q)
    }

    static func releaseSlope(_ u: Double, _ q: Double) -> Double {
        if u <= 0 || u >= 1 { return 0 }
        let t = min(u, 1 - u) / edge
        let speed = t < 1 ? t * t * (18 + t * (-32 + 15 * t)) : 1
        return -q * pow(remaining(u), q - 1) * speed
    }
}

// Очередь — фиксированный массив (без выделений в колбэке).
public final class FxDuck {
    static let reportFrames = 512
    static let reportFloor: Double = 0.001
    static let maxQueue = 256

    let sr: Double
    /// Текущее e.
    public private(set) var e: Double = 0
    var stage = 0
    var pos: Double = 0
    var e0: Double = 0
    var initialSlope: Double = 0
    var joinFrames: Double = 0
    var A: Double = 1
    var R: Double = 1
    var q: Double = 2
    // Очередь тригов по кадру: кадр, attack (мс), release (мс), curve (0…100).
    let qFrame = UnsafeMutablePointer<Int64>.allocate(capacity: FxDuck.maxQueue)
    let qAttack = UnsafeMutablePointer<Double>.allocate(capacity: FxDuck.maxQueue)
    let qRelease = UnsafeMutablePointer<Double>.allocate(capacity: FxDuck.maxQueue)
    let qCurve = UnsafeMutablePointer<Double>.allocate(capacity: FxDuck.maxQueue)
    var count = 0
    var sinceReport = 0
    var reported: Double = 0
    /// Индикация: раз в 512 отсчётов, пока e > 0.001, и раз при возврате к 0.
    public private(set) var meter: Double = 0

    public init(sampleRate: Double) {
        sr = sampleRate
        qFrame.initialize(repeating: 0, count: FxDuck.maxQueue)
        qAttack.initialize(repeating: 0, count: FxDuck.maxQueue)
        qRelease.initialize(repeating: 0, count: FxDuck.maxQueue)
        qCurve.initialize(repeating: 0, count: FxDuck.maxQueue)
    }

    deinit {
        qFrame.deallocate()
        qAttack.deallocate()
        qRelease.deallocate()
        qCurve.deallocate()
    }

    /// Триг источника в кадре frame (вставка по кадру; переполнение — самый ранний выбрасывается).
    public func trig(frame: Int64, attack: Double, release: Double, curve: Double) {
        if count >= FxDuck.maxQueue { removeFirst() }
        var k = count
        while k > 0 && qFrame[k - 1] > frame {
            qFrame[k] = qFrame[k - 1]
            qAttack[k] = qAttack[k - 1]
            qRelease[k] = qRelease[k - 1]
            qCurve[k] = qCurve[k - 1]
            k -= 1
        }
        qFrame[k] = frame
        qAttack[k] = attack.isFinite ? attack : 0
        qRelease[k] = release.isFinite ? release : 0
        qCurve[k] = curve.isFinite ? curve : 50
        count += 1
    }

    /// Остановка: будущие триги отменяются.
    public func flush() { count = 0 }

    func removeFirst() {
        var k = 1
        while k < count {
            qFrame[k - 1] = qFrame[k]
            qAttack[k - 1] = qAttack[k]
            qRelease[k - 1] = qRelease[k]
            qCurve[k - 1] = qCurve[k]
            k += 1
        }
        count -= 1
    }

    /// Округление: половина — вверх.
    static func jsRound(_ x: Double) -> Double { return (x + 0.5).rounded(.down) }

    /// Наклон на отсчёт в точке прерывания текущей огибающей.
    func slope() -> Double {
        if stage == 2 { return DuckShape.releaseSlope(pos / R, q) / R }
        guard stage == 1 else { return 0 }
        let u = pos / A
        let base = (1 - e0) * 6 * u * (1 - u) / A
        guard pos < joinFrames else { return base }
        let t = pos / joinFrames
        return base + initialSlope * (1 - t) * (1 - t) * (1 - 4 * t)
    }

    /// Повторный триг сохраняет e и его наклон. Затухающая поправка
    /// сводит прежний наклон к новой атаке, оставаясь в пределах 0…1.
    func start(_ attack: Double, _ release: Double, _ curve: Double) {
        initialSlope = slope()
        stage = 1
        pos = 0
        e0 = e
        A = Swift.max(1, FxDuck.jsRound(DuckShape.attackMs(attack) * sr / 1000))
        R = Swift.max(1, FxDuck.jsRound(DuckShape.releaseMs(release) * sr / 1000))
        q = DuckShape.exponent(curve)
        let room = initialSlope > 0 ? (1 - e0) * 0.5 : e0
        joinFrames = initialSlope == 0 ? 0 : min(A * 0.25, room / abs(initialSlope))
    }

    /// Блок n отсчётов с кадра f0: e в out (перезаписывает).
    public func process(blockStart f0: Int64, out: UnsafeMutablePointer<Float>, frames n: Int) {
        if stage == 0 && (count == 0 || qFrame[0] >= f0 + Int64(n)) {
            out.update(repeating: 0, count: n)
            return
        }
        var i = 0
        while i < n {
            // Триги этого отсчёта (опоздавшие — в первом отсчёте блока).
            while count > 0 && qFrame[0] <= f0 + Int64(i) {
                let a = qAttack[0], r = qRelease[0], c = qCurve[0]
                removeFirst()
                start(a, r, c)
            }
            var v: Double = e
            if stage == 1 {
                pos += 1
                v = e0 + (1 - e0) * DuckShape.attack(pos / A)
                if pos < joinFrames {
                    let fade = 1 - pos / joinFrames
                    v += initialSlope * pos * fade * fade * fade
                }
                if pos >= A {
                    stage = 2
                    pos = 0
                    v = 1
                }
            } else if stage == 2 {
                pos += 1
                let u: Double = pos / R
                if u >= 1 {
                    v = 0
                    stage = 0
                } else {
                    v = DuckShape.release(u, q)
                }
            }
            if !(v >= 0) { v = 0 } else if v > 1 { v = 1 }
            e = v
            out[i] = Float(v)
            i += 1
        }
        report(n)
    }

    func report(_ n: Int) {
        sinceReport += n
        let due: Bool = e > FxDuck.reportFloor ? sinceReport >= FxDuck.reportFrames : reported > FxDuck.reportFloor
        if due {
            sinceReport = 0
            reported = e
            meter = e > FxDuck.reportFloor ? e : 0
        }
    }
}
