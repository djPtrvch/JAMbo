import Foundation

// Автоматизация на таймлайне аранжировки (S15f, docs/ai/arranger.md): у дорожки — строки ручек (Track.autos), точки
// кривых — в блоках (ArrBlock.autos, x от начала блока; решение пользователя 1.11). Точка — шаг (дробный) и положение
// ручки 0…1; между точками — прямая. Кривая блока действует от его первой точки до последней, пока дорожка идёт по
// таймлайну; вне — значение ручки. Блоки между собой не соединяются (решение пользователя 1.11).

/// Точка кривой: x — шаг таймлайна, y — положение ручки 0…1.
public struct ArrAutoPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Кривая ручки param (id ручки сетки) — точки по x.
public struct ArrAutoLane: Codable, Equatable, Sendable {
    public static let maxPoints = 2048
    public var param: String
    public var points: [ArrAutoPoint]

    public init(param: String, points: [ArrAutoPoint] = []) {
        self.param = param
        self.points = points
    }

    /// Значение 0…1 на шаге x; nil — до первой точки, после последней или точек нет.
    public func value(at x: Double) -> Double? {
        return ArrAutoLane.value(points, at: x)
    }

    public static func value(_ p: [ArrAutoPoint], at x: Double) -> Double? {
        guard let first = p.first, let last = p.last, x >= first.x, x <= last.x else { return nil }
        var lo: Int = 0
        var hi: Int = p.count - 1
        while hi - lo > 1 {
            let mid: Int = (lo + hi) / 2
            if p[mid].x <= x { lo = mid } else { hi = mid }
        }
        let a: ArrAutoPoint = p[lo]
        let b: ArrAutoPoint = p[hi]
        if b.x <= a.x { return b.y }
        let f: Double = (x - a.x) / (b.x - a.x)
        return a.y + (b.y - a.y) * Swift.min(1, Swift.max(0, f))
    }
}

/// Ручки сетки, которые можно автоматизировать (все 16): параметры голоса (VoiceParam), затем Duck, Chance, Ratchet.
public enum ArrAutoTarget {
    public static let ids: [String] = VoiceParam.ids + ["sidechain", "prob", "ratchet"]
    public static let count = VoiceParam.count + 3
    public static let sidechain = VoiceParam.count
    public static let prob = VoiceParam.count + 1
    public static let ratchet = VoiceParam.count + 2

    public static func index(_ id: String) -> Int? {
        return ids.firstIndex(of: id)
    }
}

extension Track {
    /// Номер строки ручки id (nil — нет). Track.autos — строки окна AUTO (ручки); точки — в блоках (ArrBlock.autos).
    public func autoLane(_ id: String) -> Int? {
        return autos.firstIndex { $0.param == id }
    }

    /// Группы кривой ручки id на таймлайне (абсолютные шаги): у каждого блока — своя. Между группами кривой нет;
    /// точки блока — в пределах [начало, конец] блока.
    public func autoGroups(_ id: String) -> [[ArrAutoPoint]] {
        var out: [[ArrAutoPoint]] = []
        for b in blocks {
            guard let l = b.autos.first(where: { $0.param == id }) else { continue }
            let s: Double = Double(b.start)
            let len: Double = Double(b.length)
            var cur: [ArrAutoPoint] = []
            for pt in l.points where pt.x >= 0 && pt.x <= len { cur.append(ArrAutoPoint(x: s + pt.x, y: pt.y)) }
            if !cur.isEmpty { out.append(cur) }
        }
        return out
    }

    /// Все точки кривой ручки id (абсолютные шаги, по порядку блоков).
    public func autoPoints(_ id: String) -> [ArrAutoPoint] {
        return autoGroups(id).flatMap { $0 }
    }

    /// Значение кривой ручки id на шаге x (nil — вне кривых групп).
    public func autoValue(_ id: String, at x: Double) -> Double? {
        for g in autoGroups(id) {
            if let v = ArrAutoLane.value(g, at: x) { return v }
        }
        return nil
    }

    /// Точки кривой ручки id (абсолютные шаги): каждая — в свой блок (под ней; на стыке двух — в блок прошлой точки);
    /// точки вне блоков не ставятся. Строки нет — появляется (пустые точки строку не удаляют).
    public mutating func setAuto(_ id: String, _ points: [ArrAutoPoint]) {
        guard ArrAutoTarget.index(id) != nil else { return }
        var p: [ArrAutoPoint] = points.map { ArrAutoPoint(x: Swift.max(0, $0.x), y: Swift.min(1, Swift.max(0, $0.y))) }
        p.sort { $0.x < $1.x }
        if p.count > ArrAutoLane.maxPoints { p = Array(p.prefix(ArrAutoLane.maxPoints)) }
        if autoLane(id) == nil { autos.append(ArrAutoLane(param: id)) }
        var per: [[ArrAutoPoint]] = [[ArrAutoPoint]](repeating: [], count: blocks.count)
        var last: Int = -1
        for pt in p {
            var k: Int = -1
            if last >= 0 && pt.x >= Double(blocks[last].start) && pt.x <= Double(blocks[last].end) {
                k = last
            } else if let j = blocks.lastIndex(where: { pt.x >= Double($0.start) && pt.x <= Double($0.end) }) {
                k = j
            }
            if k < 0 { continue }
            last = k
            per[k].append(ArrAutoPoint(x: pt.x - Double(blocks[k].start), y: pt.y))
        }
        for k in blocks.indices {
            // Точки за краями блока (после TRIM) — не видны и не звучат; правка кривой их убирает.
            blocks[k].autos.removeAll { $0.param == id }
            if !per[k].isEmpty { blocks[k].autos.append(ArrAutoLane(param: id, points: per[k])) }
        }
    }

    public mutating func deleteAuto(_ id: String) {
        autos.removeAll { $0.param == id }
        for k in blocks.indices { blocks[k].autos.removeAll { $0.param == id } }
    }

    /// Ручная правка хранит каждую точку в её блоке.
    public mutating func addAutoPoint(_ id: String, _ point: ArrAutoPoint) {
        guard autoLane(id) != nil else { return }
        guard var k = blocks.lastIndex(where: { Double($0.start) <= point.x && point.x <= Double($0.end) }) else { return }
        if k > 0 && point.x == Double(blocks[k - 1].end) && blocks[k - 1].autos.contains(where: { $0.param == id }) {
            k -= 1
        }
        blocks[k].pinAuto(id, x: point.x - Double(blocks[k].start), y: point.y)
    }

    /// Узел на стыке хранится в двух блоках. На прямом отрезке он нужен только для воспроизведения.
    func isStraightSeam(_ id: String, block k: Int, point: ArrAutoPoint) -> Bool {
        guard let seam = autoSeam(id, block: k, point: point) else { return false }
        let left = min(k, seam.block), right = max(k, seam.block)
        guard let a = blocks[left].autos.first(where: { $0.param == id })?.points.last(where: {
            $0.x >= 0 && $0.x < Double(blocks[left].length)
        }), let b = blocks[right].autos.first(where: { $0.param == id })?.points.first(where: {
            $0.x > 0 && $0.x <= Double(blocks[right].length)
        }) else { return false }
        let distance = Double(blocks[left].length) - a.x
        return abs(point.y - (a.y + (b.y - a.y) * distance / (distance + b.x))) < 1e-9
    }

    @discardableResult
    public mutating func editAutoPoint(_ id: String, block k: Int, point i: Int,
                                       to point: ArrAutoPoint?) -> (block: Int, point: Int)? {
        guard blocks.indices.contains(k), let lane = blocks[k].autos.first(where: { $0.param == id }),
              lane.points.indices.contains(i) else { return nil }
        let oldX = Double(blocks[k].start) + lane.points[i].x
        var left = k, right = k
        while let first = blocks[left].autos.first(where: { $0.param == id })?.points.first(where: { $0.x >= 0 }),
              first.x == 0, let seam = autoSeam(id, block: left, point: first), seam.block < left { left = seam.block }
        while let last = blocks[right].autos.first(where: { $0.param == id })?.points.last(where: { $0.x <= Double(blocks[right].length) }),
              last.x == Double(blocks[right].length), let seam = autoSeam(id, block: right, point: last),
              seam.block > right { right = seam.block }
        var knots: [ArrAutoPoint] = []
        for b in left...right {
            for pt in blocks[b].autos.first(where: { $0.param == id })?.points ?? [] {
                guard pt.x >= 0 && pt.x <= Double(blocks[b].length) else { continue }
                let x = Double(blocks[b].start) + pt.x
                if knots.last?.x == x || (x != oldX && isStraightSeam(id, block: b, point: pt)) { continue }
                knots.append(ArrAutoPoint(x: x, y: pt.y))
            }
        }
        guard let n = knots.firstIndex(where: { $0.x == oldX }) else { return nil }
        var movedX: Double?
        if let point {
            let lo = n > 0 ? min(oldX, knots[n - 1].x + 0.25) : Double(blocks[left].start)
            let hi = n + 1 < knots.count ? max(oldX, knots[n + 1].x - 0.25) : Double(blocks[right].end)
            let x = min(hi, max(lo, point.x))
            knots[n] = ArrAutoPoint(x: x, y: point.y)
            movedX = x
        } else { knots.remove(at: n) }

        var hit: (Int, Int)?
        for b in left...right {
            guard let l = blocks[b].autos.firstIndex(where: { $0.param == id }) else { continue }
            let start = Double(blocks[b].start), end = Double(blocks[b].end)
            var local = blocks[b].autos[l].points.filter { $0.x < 0 || $0.x > end - start }
            for x in [start, end] {
                if let y = ArrAutoLane.value(knots, at: x) { local.append(ArrAutoPoint(x: x - start, y: y)) }
            }
            for pt in knots where pt.x > start && pt.x < end {
                local.append(ArrAutoPoint(x: pt.x - start, y: pt.y))
            }
            local.sort { $0.x < $1.x }
            if local.isEmpty { blocks[b].autos.remove(at: l) }
            else { blocks[b].autos[l].points = local }
            if let x = movedX, let index = local.firstIndex(where: { $0.x == x - start }) { hit = (b, index) }
        }
        return hit
    }

    private func autoSeam(_ id: String, block k: Int, point: ArrAutoPoint) -> (block: Int, lane: Int, point: Int)? {
        let j: Int
        let x: Double
        if point.x == 0 && k > 0 && blocks[k - 1].end == blocks[k].start {
            j = k - 1
            x = Double(blocks[j].length)
        } else if point.x == Double(blocks[k].length) && k + 1 < blocks.count && blocks[k].end == blocks[k + 1].start {
            j = k + 1
            x = 0
        } else {
            return nil
        }
        guard let lane = blocks[j].autos.firstIndex(where: { $0.param == id }),
              let i = blocks[j].autos[lane].points.firstIndex(of: ArrAutoPoint(x: x, y: point.y)) else { return nil }
        return (j, lane, i)
    }

    /// Штрих уже упрощён и отсортирован. На границах блока сохраняются значения штриха.
    public mutating func drawAuto(_ id: String, _ stroke: [ArrAutoPoint]) {
        guard let first = stroke.first, let last = stroke.last, autoLane(id) != nil else { return }
        for k in blocks.indices {
            let start: Double = Double(blocks[k].start)
            let lo: Double = max(start, first.x)
            let hi: Double = min(Double(blocks[k].end), last.x)
            guard lo <= hi, let y0 = ArrAutoLane.value(stroke, at: lo) else { continue }
            var lane = blocks[k].autos.first(where: { $0.param == id }) ?? ArrAutoLane(param: id)
            let from: Double = first.x - start
            let to: Double = last.x - start
            lane.points.removeAll { $0.x >= from && $0.x <= to }
            lane.points.append(ArrAutoPoint(x: lo - start, y: y0))
            for pt in stroke where pt.x > lo && pt.x < hi {
                lane.points.append(ArrAutoPoint(x: pt.x - start, y: pt.y))
            }
            if hi > lo, let y1 = ArrAutoLane.value(stroke, at: hi) {
                lane.points.append(ArrAutoPoint(x: hi - start, y: y1))
            }
            lane.points.sort { $0.x < $1.x }
            if let j = blocks[k].autos.firstIndex(where: { $0.param == id }) {
                blocks[k].autos[j] = lane
            } else {
                blocks[k].autos.append(lane)
            }
        }
    }

    /// Корзина: вся автоматизация дорожки (строки и точки блоков).
    public mutating func clearAllAutos() {
        autos = []
        for k in blocks.indices { blocks[k].autos = [] }
    }

    /// Проект прежнего формата: точки кривых дорожки — в блоки под ними; на краях блоков, через которые кривая
    /// проходила, — точки (внутри блоков звучит как раньше; в промежутках — значение ручки). У строк точек не остаётся.
    mutating func migrateAutos() {
        let old: [ArrAutoLane] = autos.filter { !$0.points.isEmpty }
        if old.isEmpty { return }
        for l in old {
            setAuto(l.param, l.points)
            for k in blocks.indices {
                for e in [blocks[k].start, blocks[k].end] {
                    if let v = l.value(at: Double(e)) { blocks[k].pinAuto(l.param, x: Double(e - blocks[k].start), y: v) }
                }
            }
        }
        for k in autos.indices { autos[k].points = [] }
    }

    /// LINK прежних проектов (1.11): у блоков вплотную — точки на стыке по прямой LINK (звучит как раньше); через
    /// промежуток не соединяется (там — значение ручки).
    mutating func dropLegacyLinks() {
        for i in blocks.indices where blocks[i].legacyLink {
            blocks[i].legacyLink = false
            guard i + 1 < blocks.count, blocks[i].end == blocks[i + 1].start else { continue }
            let e: Double = Double(blocks[i].end)
            for l in blocks[i].autos {
                guard let a = l.points.last(where: { $0.x <= Double(blocks[i].length) }),
                      let nl = blocks[i + 1].autos.first(where: { $0.param == l.param }),
                      let b = nl.points.first(where: { $0.x >= 0 }) else { continue }
                let ax: Double = Double(blocks[i].start) + a.x
                let bx: Double = e + b.x
                let y: Double = bx > ax ? a.y + (b.y - a.y) * (e - ax) / (bx - ax) : b.y
                blocks[i].pinAuto(l.param, x: e - Double(blocks[i].start), y: y)
                blocks[i + 1].pinAuto(l.param, x: 0, y: y)
            }
        }
    }
}

extension ArrAutoLane {
    /// Упрощение записи (Рамер — Дуглас — Пекер по значению): точка уходит, если кривая без неё отклоняется не больше
    /// tol (доля хода ручки); концы остаются.
    public static func simplify(_ p: [ArrAutoPoint], tol: Double) -> [ArrAutoPoint] {
        if p.count <= 2 { return p }
        var keep: [Bool] = [Bool](repeating: false, count: p.count)
        keep[0] = true
        keep[p.count - 1] = true
        var stack: [(Int, Int)] = [(0, p.count - 1)]
        while let (a, b) = stack.popLast() {
            if b - a < 2 { continue }
            var worst: Double = -1
            var at: Int = -1
            let dx: Double = p[b].x - p[a].x
            var i: Int = a + 1
            while i < b {
                let f: Double = dx > 0 ? (p[i].x - p[a].x) / dx : 0
                let y: Double = p[a].y + (p[b].y - p[a].y) * f
                let d: Double = abs(p[i].y - y)
                if d > worst {
                    worst = d
                    at = i
                }
                i += 1
            }
            if worst > tol && at > 0 {
                keep[at] = true
                stack.append((a, at))
                stack.append((at, b))
            }
        }
        var out: [ArrAutoPoint] = []
        for (i, pt) in p.enumerated() where keep[i] { out.append(pt) }
        return out
    }
}

extension Track {
    /// Записанный кусок кривой ручки id (S15f3): точки на участке [первая, последняя] заменяются куском (упрощённым);
    /// вне участка — не трогаются. Кривой нет — появляется.
    public mutating func recordAuto(_ id: String, _ take: [ArrAutoPoint], tol: Double = 0.01) {
        guard let a = take.first, let b = take.last, ArrAutoTarget.index(id) != nil else { return }
        let piece: [ArrAutoPoint] = ArrAutoLane.simplify(take, tol: tol)
        var pts: [ArrAutoPoint] = autoPoints(id)
        pts.removeAll { $0.x >= a.x && $0.x <= b.x }
        pts.append(contentsOf: piece)
        setAuto(id, pts)
    }
}

// Запись — как у синтезированной, но без своего перечисления CodingKeys (общий CaseKey; объём сборки, 18.11).
extension ArrAutoPoint {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        x = try c.read(Double.self, "x")
        y = try c.read(Double.self, "y")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(x, "x")
        try c.write(y, "y")
    }
}

// Запись — как у синтезированной, но без своего перечисления CodingKeys (общий CaseKey; объём сборки, 18.11).
extension ArrAutoLane {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        param = try c.read(String.self, "param")
        points = try c.read([ArrAutoPoint].self, "points")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(param, "param")
        try c.write(points, "points")
    }
}
