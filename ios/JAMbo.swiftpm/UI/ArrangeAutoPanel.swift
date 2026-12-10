import SwiftUI

/// Окно AUTO аранжировщика (S15f2, решения пользователя): на месте строки дорожек, секвенсора и клавиатуры. Слева, под
/// заголовками дорожек, — список кривых выбранной дорожки (строки, прокрутка) и под ним «+» (пунктир, как у миниатюр
/// страниц): тап — ручки сетки дорожки, выбранная добавляется строкой. Справа, под таймлайном, — кривая выбранной строки
/// в том же масштабе и прокрутке. Тап по строке — её кривая; двойной тап — CLEAR (точки), DELETE (строка). В поле кривой:
/// двойной тап — поставить или удалить точку, сдвиг точки — двигать; сдвиг по пустому — прокрутка, два пальца —
/// масштаб по времени.
struct ArrAutoPanel: View {
    let model: AppModel
    @State private var adding: Bool = false
    @State private var laneMenu: String? = nil

    var body: some View {
        let t: Int = model.arrAutoTrack ?? -1
        return layerStack(alignment: .topLeading) {
            horizontalStack(spacing: 0) {
                ArrAutoList(model: model, adding: $adding, laneMenu: $laneMenu)
                    .padding(.trailing, Layout.gap)
                    .fixedFrame(width: ArrMetrics.headerW)
                ArrAutoCurve(model: model)
                // Место измерителя справа — как у окна аранжировщика (поле кривой ровно под таймлайном).
                Color.clear.fixedFrame(width: Layout.meterWidth).padding(.leading, Layout.gap)
            }
            if adding || laneMenu != nil {
                // Тап мимо меню закрывает его.
                Color.black.opacity(0.001).rectangularHitArea().onTapGesture { close() }
            }
            if adding && t >= 0 {
                AnyView(ArrAutoAddMenu(model: model, track: t) { close() }
                    .offset(x: ArrMetrics.headerW, y: 0))
            }
            if let id = laneMenu, t >= 0 {
                AnyView(ArrAutoLaneMenu(model: model, track: t, param: id) { close() }
                    .offset(x: ArrMetrics.headerW, y: 0))
            }
        }
        .background(theme.bg)
        .rectangularHitArea()
    }

    private func close() {
        adding = false
        laneMenu = nil
    }
}

/// Список кривых дорожки: строка — имя ручки (выбранная — жёлтая рамка); под строками — «+».
struct ArrAutoList: View {
    static let rowH: CGFloat = 40
    let model: AppModel
    @Binding var adding: Bool
    @Binding var laneMenu: String?
    @State private var lastTap: (at: Date, id: String)? = nil

    var body: some View {
        let t: Int = model.arrAutoTrack ?? -1
        let autos: [ArrAutoLane] = t >= 0 ? model.project.tracks[t].autos : []
        let cur: String = model.arrAutoParam(t)?.id ?? ""
        return MenuScroll {
            verticalStack(spacing: 4) {
                ForEach(0..<autos.count, id: \.self) { k in
                    row(t, autos[k].param, selected: autos[k].param == cur)
                }
                if t >= 0 {
                    PlusThumb()
                        .fixedFrame(height: ArrAutoList.rowH)
                        .rectangularHitArea()
                        .onTapGesture { adding = true }
                }
            }
        }
    }

    private func row(_ t: Int, _ id: String, selected: Bool) -> some View {
        Text(model.arrAutoLabel(t, id))
            .font(.system(size: 12, weight: selected ? .heavy : .semibold))
            .lineLimit(1)
            .foregroundStyle(theme.text)
            .padding(.horizontal, 10)
            .flexibleFrame(maxWidth: .infinity, alignment: .leading)
            .fixedFrame(height: ArrAutoList.rowH)
            // Цветом поля кривой (решение пользователя).
            .framed(theme.panel, line: selected ? theme.accent : Color.clear, radius: 6)
            .rectangularHitArea()
            .onTapGesture { tapped(id) }
    }

    /// Тап — кривая строки; второй тап за 0,3 с — меню CLEAR, DELETE.
    private func tapped(_ id: String) {
        let now = Date()
        let double: Bool = lastTap.map { $0.id == id && now.timeIntervalSince($0.at) < 0.3 } ?? false
        lastTap = double ? nil : (now, id)
        model.arrAutoId = id
        if double { laneMenu = id }
    }
}

/// «+»: ручки сетки дорожки, 4 в ряд (у которых строка есть — горят): новая строка — пустая кривая, точки ставят тапом.
struct ArrAutoAddMenu: View {
    static let width: CGFloat = 400
    let model: AppModel
    let track: Int
    let done: () -> Void

    var body: some View {
        let knobs: [ParamDef] = model.arrAutoKnobs(track)
        let have: [Bool] = knobs.map { model.project.tracks[track].autoLane($0.id) != nil }
        let cols: [GridItem] = [GridItem](repeating: GridItem(.flexible(), spacing: 6), count: 4)
        return LazyVGrid(columns: cols, spacing: 6) {
            ForEach(0..<knobs.count, id: \.self) { i in
                MenuItem(title: knobs[i].label, current: have[i]) {
                    done()
                    model.arrAutoAdd(track: track, knobs[i].id)
                }
            }
        }
        .fixedFrame(width: ArrAutoAddMenu.width)
        .menuPanel()
    }
}

/// Меню строки (двойной тап): CLEAR — точки убрать, DELETE — убрать строку.
struct ArrAutoLaneMenu: View {
    let model: AppModel
    let track: Int
    let param: String
    let done: () -> Void

    var body: some View {
        verticalStack(spacing: 6) {
            MenuItem(title: "CLEAR") {
                done()
                model.arrAutoSet(track: track, param, [])
            }
            MenuItem(title: "DELETE", red: true) {
                done()
                model.arrAutoDelete(track: track, param)
            }
        }
        .fixedFrame(width: 180)
        .menuPanel()
    }
}

/// Поле кривой: сетка тактов как у таймлайна, петля, ровная серая линия — значение ручки (вне кривой звучит оно),
/// кривая — жёлтая линия с точками (действует от первой точки до последней), курсор.
struct ArrAutoCurve: View {
    let model: AppModel
    @State private var touches = ArrAutoTouches()

    var body: some View {
        let p: Project = model.project
        let port: ArrPort = model.arrPort
        let t: Int = model.arrAutoTrack ?? -1
        let param: ParamDef? = model.arrAutoParam(t)
        return measuredView { geo in
            let m = ArrMetrics(size: geo.size, port: port, tracks: p.tracks.count, end: model.arrViewEnd,
                               expanded: model.settings.arrangeExpanded, ref: model.arrRefShown)
            Canvas { ctx, size in
                let d = ArrAutoDraw(ctx: ctx, m: m, theme: theme)
                d.grid(p)
                if let pd = param, t >= 0 { d.curve(p, t, pd) }
            }
            .overlay { ArrCursorLayer(model: model, m: m, head: false) }
            .overlay(alignment: .topLeading) { title(p, t, param) }
            .rectangularHitArea()
            .gesture(touch(geo.size))
        }
        .background(theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: Layout.radius))
    }

    /// Слева сверху: дорожка и ручка (при MIX и MST — подсказка).
    private func title(_ p: Project, _ t: Int, _ param: ParamDef?) -> some View {
        let name: String = t >= 0 && t < p.tracks.count ? p.tracks[t].name : ""
        let s: String = t < 0 ? "SELECT A TRACK" : name + " · " + (param.map { model.arrAutoLabel(t, $0.id) } ?? "TAP + TO ADD")
        return Text(s)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(theme.dim)
            .padding(.leading, 8)
            .padding(.top, 5)
            .allowsHitTesting(false)
    }

    private func touch(_ size: CGSize) -> some Gesture {
        SpatialEventGesture(coordinateSpace: .local)
            .onChanged { e in apply(e, size) }
            .onEnded { e in apply(e, size) }
    }

    private func apply(_ events: SpatialEventCollection, _ size: CGSize) {
        let p: Project = model.project
        let expanded: Bool = model.settings.arrangeExpanded
        let m = ArrMetrics(size: size, port: model.arrPort, tracks: p.tracks.count, end: model.arrViewEnd, expanded: expanded, ref: model.arrRefShown)
        var port: ArrPort = model.arrPort
        touches.handle(events, port: &port, m, model)
        let c = ArrMetrics(size: size, port: port, tracks: p.tracks.count, end: model.arrViewEnd, expanded: expanded, ref: model.arrRefShown)
        let next = ArrPort(stepW: port.stepW == nil ? nil : c.stepW, x: c.x, y: port.y, rowH: port.rowH)
        if next != model.arrPort { model.arrPort = next }
    }
}

/// Значение 0…1 ↔ высота поля кривой: сверху место под подпись.
enum ArrAutoGeo {
    static let top: CGFloat = 24
    static let bottom: CGFloat = 10

    static func y(_ v: Double, _ h: CGFloat) -> CGFloat {
        return top + CGFloat(1 - v) * max(1, h - top - bottom)
    }

    static func value(_ y: CGFloat, _ h: CGFloat) -> Double {
        let n: CGFloat = 1 - (y - top) / max(1, h - top - bottom)
        return Double(min(1, max(0, n)))
    }
}

/// Рисование поля кривой.
struct ArrAutoDraw {
    let ctx: GraphicsContext
    let m: ArrMetrics
    let theme: Theme

    /// Петля (бледная полоса) и линии тактов и сетки — как на таймлайне.
    func grid(_ p: Project) {
        let h: CGFloat = m.size.height
        let a: Arrangement = p.arrange
        if a.hasLoop {
            let x0: CGFloat = m.stepX(Double(a.loopFrom))
            let x1: CGFloat = m.stepX(Double(a.loopTo))
            ctx.fill(Path(CGRect(x: x0, y: 0, width: max(2, x1 - x0), height: h)),
                     with: .color(theme.accent.opacity(a.loop ? 0.08 : 0.04)))
        }
        let first: Int = max(0, Int(m.step(at: 0)))
        let last: Int = Int(m.step(at: m.size.width)) + 1
        let g: Int = max(1, a.gridSteps)
        let fine: Bool = CGFloat(g) * m.stepW >= 8
        var s: Int = first - first % g
        while s <= last {
            let bar: Bool = s % ArrMetrics.stepsPerBar == 0
            if bar || fine {
                let x: CGFloat = m.stepX(Double(s))
                let c: Color = bar ? theme.gridStrong : theme.grid
                let w: CGFloat = s % ArrMetrics.stepsPer4Bars == 0 ? 2 : 1
                if x >= 1 { ctx.fill(Path(CGRect(x: x, y: 0, width: w, height: h)), with: .color(c)) }
            }
            s += g
        }
    }

    /// Серая линия — значение ручки; кривая — жёлтая линия с точками.
    func curve(_ p: Project, _ t: Int, _ pd: ParamDef) {
        let h: CGFloat = m.size.height
        let base: Double = pd.toNorm(p.tracks[t].params[pd.id] ?? pd.def)
        let by: CGFloat = ArrAutoGeo.y(base, h)
        ctx.fill(Path(CGRect(x: 0, y: by - 0.5, width: m.size.width, height: 1)), with: .color(theme.dim.opacity(0.6)))
        // Кривая — по группам (блоки): между группами линии нет.
        var line = Path()
        var dots = Path()
        for (k, block) in p.tracks[t].blocks.enumerated() {
            guard let lane = block.autos.first(where: { $0.param == pd.id }) else { continue }
            let g = lane.points.filter { $0.x >= 0 && $0.x <= Double(block.length) }
            for (i, pt) in g.enumerated() {
                let x: CGFloat = m.stepX(Double(block.start) + pt.x)
                let y: CGFloat = ArrAutoGeo.y(pt.y, h)
                if i == 0 { line.move(to: CGPoint(x: x, y: y)) } else { line.addLine(to: CGPoint(x: x, y: y)) }
                if !p.tracks[t].isStraightSeam(pd.id, block: k, point: pt) && x >= -6 && x <= m.size.width + 6 { dots.addEllipse(in: CGRect(x: x - 4, y: y - 4, width: 8, height: 8)) }
            }
        }
        ctx.stroke(line, with: .color(theme.accent), lineWidth: 2)
        ctx.fill(dots, with: .color(theme.accent))
    }
}

/// Касания поля кривой: у точки (до 24 pt) — перетаскивание (одна запись UNDO) или двойной тап (удалить); по пустому
/// тап — новая точка, сдвиг — прокрутка по времени; два пальца — масштаб по времени (точка между пальцами на месте) и
/// прокрутка. Карандаш (решение пользователя) — палец рисует кривую: на пройденном участке точки заменяются нарисованными
/// (узлы — по сетке при SNAP TO GRID, иначе четверть шага; упрощённо), одна запись UNDO на жест; прокрутка и масштаб —
/// при выключенных карандаше и ластике. Ластик — палец стирает точки кривой на пройденном участке.
final class ArrAutoTouches {
    enum Mode { case idle, tap, point, scroll, zoom, draw }

    private var points: [SpatialEventCollection.Event.ID: CGPoint] = [:]
    private var mode: Mode = .idle
    private var start: CGPoint = .zero
    private var base = ArrPort()
    private var spread0: CGFloat = 0
    private var mid: CGFloat = 0
    private var track: Int = -1
    private var param: String = ""
    private var hit: (block: Int, point: Int)? = nil
    private var moved: Bool = false
    private var lastTap: (at: Date, point: CGPoint, block: Int?, index: Int?, track: Int, param: String)? = nil
    /// Рисование: значение в узле (ключ — номер узла: шаг сетки при SNAP TO GRID, иначе четверть шага), последний
    /// узел под пальцем, шаг узлов (в шагах транспорта).
    private var stroke: [Int: Double] = [:]
    private var quantum: Double = 1
    private var drawFinger: SpatialEventCollection.Event.ID? = nil
    private var lastKey: Int? = nil

    func handle(_ events: SpatialEventCollection, port: inout ArrPort, _ m: ArrMetrics, _ model: AppModel) {
        for e in events {
            if mode == .draw && e.id == drawFinger && (e.phase == .active || e.phase == .ended) {
                draw(e.location, m, model)
            }
            if e.phase == .active {
                points[e.id] = e.location
                continue
            }
            if points.removeValue(forKey: e.id) != nil && points.isEmpty {
                finish(model, m, ended: e.phase == .ended)
            }
        }
        if points.isEmpty || mode == .draw { return }
        let p: [CGPoint] = Array(points.values)
        if p.count >= 2 && mode != .zoom && mode != .point {
            beginZoom(p[0], p[1], m)
        } else if p.count == 1 && mode == .idle, let finger = points.first {
            begin(finger.value, m, model)
            if mode == .draw {
                drawFinger = finger.key
                draw(finger.value, m, model)
                return
            }
        }
        move(p, &port, m, model)
    }

    private func begin(_ p: CGPoint, _ m: ArrMetrics, _ model: AppModel) {
        start = p
        base = ArrPort(stepW: m.stepW, x: m.x, y: model.arrPort.y, rowH: model.arrPort.rowH)
        moved = false
        hit = nil
        mode = .tap
        guard let t = model.arrAutoTrack, let pd = model.arrAutoParam(t) else {
            track = -1
            return
        }
        track = t
        param = pd.id
        if model.arrDraw {
            mode = .draw
            stroke = [:]
            lastKey = nil
            // Узлы карандаша — по сетке таймлайна при SNAP TO GRID, иначе четверть шага (как точки без привязки).
            let a: Arrangement = model.project.arrange
            quantum = a.snap ? Double(max(1, a.gridSteps)) : 0.25
            model.beginGesture()
            return
        }
        var best: CGFloat = 24
        for (k, block) in model.project.tracks[t].blocks.enumerated() {
            guard let lane = block.autos.first(where: { $0.param == pd.id }) else { continue }
            for (i, pt) in lane.points.enumerated() where pt.x >= 0 && pt.x <= Double(block.length) {
                let x: CGFloat = m.stepX(Double(block.start) + pt.x)
                if model.project.tracks[t].isStraightSeam(pd.id, block: k, point: pt) { continue }
                let d: CGFloat = hypot(x - p.x, ArrAutoGeo.y(pt.y, m.size.height) - p.y)
                if d < best {
                    best = d
                    hit = (k, i)
                }
            }
        }
        if hit != nil { mode = .point }
    }

    /// Карандаш: значение под пальцем — в ближайший узел (быстрый мазок — узлы между прошлым и этим по прямой); точки
    /// кривой на участке мазка заменяются нарисованными (упрощёнными).
    private func draw(_ p: CGPoint, _ m: ArrMetrics, _ model: AppModel) {
        let q: Double = quantum
        let key: Int = max(0, Int((m.step(at: p.x) / q).rounded()))
        let v: Double = ArrAutoGeo.value(p.y, m.size.height)
        if lastKey == key && stroke[key] == v { return }
        if let k0 = lastKey, let v0 = stroke[k0], abs(key - k0) > 1 {
            let n: Int = abs(key - k0)
            let dir: Int = key > k0 ? 1 : -1
            var i: Int = 1
            while i < n {
                let f: Double = Double(i) / Double(n)
                stroke[k0 + i * dir] = v0 + (v - v0) * f
                i += 1
            }
        }
        stroke[key] = v
        lastKey = key
        let drawn: [ArrAutoPoint] = stroke.keys.sorted().map { ArrAutoPoint(x: Double($0) * q, y: stroke[$0] ?? 0) }
        model.arrAutoDraw(track: track, param, ArrAutoLane.simplify(drawn, tol: 0.005))
    }

    private func move(_ p: [CGPoint], _ port: inout ArrPort, _ m: ArrMetrics, _ model: AppModel) {
        let far: Bool = hypot(p[0].x - start.x, p[0].y - start.y) > ArrTouches.slop
        switch mode {
        case .tap:
            if far { mode = .scroll }
            if mode == .scroll { port.x = base.x - (p[0].x - start.x) }
        case .scroll:
            port.x = base.x - (p[0].x - start.x)
        case .point:
            if far && !moved {
                moved = true
                model.beginGesture()
            }
            if moved { drag(p[0], m, model) }
        case .zoom:
            if p.count >= 2 { zoom(p[0], p[1], &port, m) }
        case .draw, .idle:
            break
        }
    }

    /// Точка за пальцем: шаг — с привязкой (магнит — линии сетки), не дальше соседних точек.
    private func drag(_ p: CGPoint, _ m: ArrMetrics, _ model: AppModel) {
        guard let hit else { return }
        let point = ArrAutoPoint(x: model.arrAutoSnap(m.step(at: p.x)), y: snapY(p.y, m, model))
        self.hit = model.arrAutoEditPoint(track: track, param, block: hit.block, index: hit.point, to: point)
    }

    private func finish(_ model: AppModel, _ m: ArrMetrics, ended: Bool) {
        let was: Mode = mode
        mode = .idle
        if was == .draw {
            model.endGesture()
            stroke = [:]
            drawFinger = nil
            lastKey = nil
            return
        }
        if track < 0 || !ended {
            if was == .point && moved { model.endGesture() }
            return
        }
        switch was {
        case .tap:
            guard isDouble() else { return }
            let point = ArrAutoPoint(x: model.arrAutoSnap(m.step(at: start.x)), y: snapY(start.y, m, model))
            model.arrAutoAddPoint(track: track, param, point)
        case .point:
            if moved {
                lastTap = nil
                model.endGesture()
            } else if isDouble(), let hit {
                model.arrAutoEditPoint(track: track, param, block: hit.block, index: hit.point, to: nil)
            }
        default:
            break
        }
    }

    /// Значение точки по высоте: с магнитом ближе 10 pt к серой линии (значение ручки) — ровно на неё.
    private func snapY(_ y: CGFloat, _ m: ArrMetrics, _ model: AppModel) -> Double {
        let v: Double = ArrAutoGeo.value(y, m.size.height)
        guard model.project.arrange.snap, track >= 0 && track < model.project.tracks.count,
              let pd = model.arrAutoParam(track) else { return v }
        let base: Double = pd.toNorm(model.project.tracks[track].params[pd.id] ?? pd.def)
        return abs(ArrAutoGeo.y(base, m.size.height) - y) < 10 ? base : v
    }

    /// Второй тап по точке за 0,3 с.
    private func isDouble() -> Bool {
        let now = Date()
        var d: Bool = false
        if let l = lastTap {
            d = l.track == track && l.param == param && l.block == hit?.block && l.index == hit?.point
                && now.timeIntervalSince(l.at) < ArrTouches.doubleTap && hypot(l.point.x - start.x, l.point.y - start.y) < 30
        }
        lastTap = d ? nil : (now, start, hit?.block, hit?.point, track, param)
        return d
    }

    private func beginZoom(_ a: CGPoint, _ b: CGPoint, _ m: ArrMetrics) {
        mode = .zoom
        spread0 = max(20, abs(a.x - b.x))
        mid = (a.x + b.x) / 2
        base = ArrPort(stepW: m.stepW, x: m.x, y: base.y, rowH: base.rowH)
    }

    private func zoom(_ a: CGPoint, _ b: CGPoint, _ port: inout ArrPort, _ m: ArrMetrics) {
        let w0: CGFloat = base.stepW ?? m.stepW
        let k: CGFloat = max(20, abs(a.x - b.x)) / spread0
        let w: CGFloat = ArrMetrics.clampStep(w0 * k, width: m.size.width)
        let cx: CGFloat = (a.x + b.x) / 2
        port.stepW = w
        port.x = (base.x + mid) / w0 * w - cx
    }
}
