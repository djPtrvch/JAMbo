import Core
import SwiftUI

/// Строка редактора сэмпла: имя и длина (во время записи — «REC · источник» и время), WARP, REC (S11e), ▶, MONO, CUT, TRIM,
/// NORMALIZE, CLEAR, LOAD и SAVE (браузер библиотеки, S11b; перед ✕), ✕ — по кнопкам верхней панели (aligned).
/// В режиме WARP вместо ▶…CLEAR — строка WarpBar (LOAD и SAVE остаются).
struct EditorBar: View {
    let model: AppModel
    let key: String
    let data: SampleData?
    let sel: EditorSelection

    @State private var barX: CGFloat = 0

    var body: some View {
        if model.topFrames.ready { aligned } else { plain }
    }

    /// Решение пользователя: имя — до SCALE верхней панели; с него ▶ и REC шириной кнопок аранжировщика, за ними
    /// WARP и MONO, CUT, TRIM, NORMALIZE, CLEAR поровну до левого края PATTERNS (в WARP вместо MONO…CLEAR — строка WarpBar
    /// без ▶); с PATTERNS — LOAD и SAVE поровну до ✕ (квадратная).
    private var aligned: some View {
        let top: TopFrames = model.topFrames
        let g: CGFloat = Layout.gap
        let infoW: CGFloat = max(60, top.scale.minX - barX - g)
        // ▶ и REC — шириной кнопок аранжировщика (четыре в ширину левой колонки).
        let w: CGFloat = (Layout.leftColumn - 3 * g) / 4
        // WARP и правка (или строка WARP) — от REC до левого края PATTERNS: LOAD и SAVE стоят с него и не меняют
        // ширину при WARP (решение пользователя).
        let midX: CGFloat = top.scale.minX + 2 * w + 2 * g
        let midW: CGFloat = max(0, top.patterns.minX - g - midX)
        // WARP и соседние действия делят доступную ширину поровну.
        let columns: CGFloat = model.editorWarp ? 7 : 6
        let warpW = max(0, (midW - (columns - 1) * g) / columns)
        return horizontalStack(spacing: g) {
            infoText.fixedFrame(width: infoW, alignment: .leading)
            playButton.fixedFrame(width: w)
            SampleRecButton(model: model).fixedFrame(width: w)
            horizontalStack(spacing: g) {
                // Роли куска (держат флажок нарезки): WARP скрыт, роли — поровну на всё место (7.11).
                if model.roleFlag == nil || model.editorWarp { warpButton.fixedFrame(width: warpW) }
                if model.editorWarp {
                    WarpBar(model: model, data: data, showPlay: false)
                } else if model.roleFlag != nil {
                    roleButtons
                } else {
                    monoButton
                    cutButton
                    ToolButton(title: "TRIM", enabled: data != nil && !sel.full, width: nil, quiet: true) { model.trimSample(sel.a, sel.b) }
                    ToolButton(title: "NORMALIZE", enabled: data != nil, width: nil, quiet: true) { model.normalizeSample() }
                    clearButton
                }
            }
            .fixedFrame(width: midW)
            loadSave
            ToolButton(title: "✕", width: model.barH) { model.closeEditor() }
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("root")).minX } action: { barX = $0 }
    }

    /// Флажок нарезки держат 0,5 с, не двигая: роль куска для случайной нарезки (выбранная — жёлтая; тап по ней — снять).
    @ViewBuilder
    private var roleButtons: some View {
        let cur: SliceRhythm.Role? = model.heldSliceRole
        ForEach(SliceRhythm.order, id: \.rawValue) { r in
            ToolButton(title: SliceRhythm.roleNames[r.rawValue], lit: cur == r, width: nil) { model.setHeldSliceRole(r) }
        }
    }

    private var monoButton: some View {
        ToolButton(title: "MONO", enabled: (data?.channels ?? 1) == 2, width: nil, quiet: true) { model.monoSample() }
    }

    /// CUT — вырезать выделенное маркерами обрезки (стык — кроссфейд 5 мс).
    private var cutButton: some View {
        ToolButton(title: "CUT", enabled: data != nil && !sel.full, width: nil, quiet: true) { model.cutSample(sel.a, sel.b) }
    }

    private var clearButton: some View {
        ToolButton(title: "CLEAR", enabled: data != nil && model.sampleRec.take == nil, width: nil, quiet: true) { model.clearSample() }
    }

    /// ▶ без жёлтой подсветки (решение пользователя); во время прослушивания — ■; в WARP — по карте варпинга.
    private var playButton: some View {
        PlayToolButton(on: model.previewOn, enabled: data != nil) {
            if model.editorWarp { model.toggleWarpPreview() } else { model.togglePreview(sel.a, sel.b) }
        }
    }

    private var infoText: some View {
        Text(info)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(theme.text)
            .lineLimit(2)
            .padding(.horizontal, 10)
    }

    private var warpButton: some View {
        ToolButton(title: "WARP", enabled: data != nil && model.sampleRec.take == nil, lit: model.editorWarp,
                   width: nil, quiet: true) { model.toggleWarp() }
    }

    /// LOAD и SAVE — перед ✕, жирным.
    @ViewBuilder
    private var loadSave: some View {
        ToolButton(title: "LOAD", width: nil, bold: true) { model.openBrowser(.load(steps: [])) }
        ToolButton(title: "SAVE", enabled: data != nil, width: nil, bold: true) { model.openBrowser(.saveSample(key)) }
    }

    /// Пока рамки верхней панели неизвестны (первый кадр): прежняя раскладка.
    private var plain: some View {
        let scale: CGRect = model.sampleRec.scaleFrame
        // Имя — слева до SCALE верхней панели; от её левого края — кнопки равной ширины (✕ — квадратная).
        let infoW: CGFloat = scale.width > 0 ? max(60, scale.minX - barX - Layout.gap) : 0
        return horizontalStack(spacing: Layout.gap) {
            Text(info)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.text)
                .lineLimit(2)
                .padding(.horizontal, 10)
                .fixedFrame(width: infoW > 0 ? infoW : nil, alignment: .leading)
                .flexibleFrame(maxWidth: infoW > 0 ? nil : .infinity, alignment: .leading)
            SampleRecButton(model: model)
            if model.editorWarp {
                AnyView(WarpBar(model: model, data: data))
            } else if model.roleFlag != nil {
                AnyView(roleButtons)
            } else {
                AnyView(tools(play: true))
            }
            if model.roleFlag == nil || model.editorWarp { warpButton }
            loadSave
            ToolButton(title: "✕", width: model.barH) { model.closeEditor() }
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("root")).minX } action: { barX = $0 }
    }

    /// ▶ и правка сэмпла (вне WARP).
    @ViewBuilder
    private func tools(play: Bool) -> some View {
        if play { playButton }
        monoButton
        cutButton
        ToolButton(title: "TRIM", enabled: data != nil && !sel.full, width: nil, quiet: true) { model.trimSample(sel.a, sel.b) }
        ToolButton(title: "NORMALIZE", enabled: data != nil, width: nil, quiet: true) { model.normalizeSample() }
        ToolButton(title: "CLEAR", enabled: data != nil && model.sampleRec.take == nil, width: nil, quiet: true) { model.clearSample() }
    }

    private var info: String {
        if let t = model.sampleRec.take {
            return "REC · " + t.name + "\n" + Capture.time(Double(model.sampleRec.seconds)) + " / "
                + Capture.time(Double(Capture.maxSeconds))
        }
        guard let d = data else { return "SAMPLE\nEDITOR" }
        let dur: Double = d.duration
        let len: String = sel.full ? EditorDraw.time(dur) : EditorDraw.time((sel.b - sel.a) * dur) + " of " + EditorDraw.time(dur)
        return model.sampleName(key) + "\n" + len + (d.channels == 2 ? " · ST" : " · M")
    }
}

/// Кнопка строки окна (как кнопки EQ): тап — действие; неактивная — серая; lit — жёлтая; ширина nil — по месту.
struct ToolButton: View {
    let title: String
    var enabled: Bool = true
    var lit: Bool = false
    var width: CGFloat? = 76
    /// Жирный шрифт (в редакторе сэмпла — LOAD и SAVE; остальные — обычным).
    var bold: Bool = false
    /// Второстепенная кнопка (18.11, решение пользователя): правки сэмпла и WARP в строке редактора — на подложке
    /// темнее (panel), как поля в окнах модулей мастера; LOAD, SAVE, ▶ и REC — на обычной (panel2).
    var quiet: Bool = false
    let action: () -> Void

    var body: some View {
        let fg: Color = !enabled ? theme.off : (lit ? theme.onAccent : theme.text)
        let bg: Color = lit ? theme.accent : (quiet ? theme.panel : theme.panel2)
        return Button(action: action) {
            Text(title).font(.system(size: 13, weight: bold ? .bold : .regular)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(fg)
                .fixedFrame(width: width)
                .flexibleFrame(maxWidth: width == nil ? .infinity : nil, maxHeight: .infinity)
                .background(bg, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// Кнопка строки с удержанием (0,5 с): тап и удержание — разные действия; strike — надпись зачёркнута (выключено).
struct HoldToolButton: View {
    let title: String
    var enabled: Bool = true
    var lit: Bool = false
    var strike: Bool = false
    let tap: () -> Void
    let hold: () -> Void

    var body: some View {
        let fg: Color = !enabled ? theme.off : (lit ? theme.onAccent : (strike ? theme.dim : theme.text))
        let gesture = LongPressGesture(minimumDuration: 0.5).onEnded { _ in hold() }
            .exclusively(before: TapGesture().onEnded { tap() })
        return Text(title).font(.system(size: 13)).strikethrough(strike).lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(fg)
            // Второстепенная кнопка строки редактора (WARP) — на подложке темнее, как ToolButton quiet.
            .tile(lit ? theme.accent : theme.panel, radius: 8)
            .rectangularHitArea()
            .gesture(gesture)
            .allowsHitTesting(enabled)
    }
}

/// ▶ / ■ строки редактора: треугольник высотой с кружок REC (10 pt), во время прослушивания — квадрат, как у REC.
struct PlayToolButton: View {
    let on: Bool
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        let fg: Color = enabled ? theme.text : theme.off
        return Button(action: action) {
            Group {
                if on {
                    RoundedRectangle(cornerRadius: 2).fill(fg).fixedFrame(width: 9, height: 9)
                } else {
                    PlayTriangle().fill(fg).fixedFrame(width: 9, height: 10)
                }
            }
            .tile(theme.panel2, radius: 8)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// Треугольник ▶ (остриём вправо) во весь прямоугольник.
struct PlayTriangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Цвета темы для Canvas редактора (класс — копия одной ссылкой, поля неизменяемые).
final class EditorColors {
    let ink: Color
    let line: Color
    let dim: Color
    let accent: Color
    let rec: Color
    let track: Color
    let scrim: Color
    let bg: Color

    init(theme: Theme) {
        ink = theme.text
        line = theme.line
        dim = theme.dim
        accent = theme.accent
        rec = theme.rec
        track = theme.meterTrack
        scrim = theme.bg.opacity(0.6)
        bg = theme.bg
    }
}

/// Рисование редактора: каналы, обрезка, флажки нарезки, полосы воспроизведения, полоса прокрутки.
enum EditorDraw {
    static func time(_ s: Double) -> String {
        return s < 10 ? String(format: "%.3f s", s) : String(format: "%.2f s", s)
    }

    /// Тело флажка — по центру линии маркера.
    static func flagRect(_ x: CGFloat, _ label: String) -> CGRect {
        // Все флажки редактора (нарезка, WARP сверху и снизу) — одного размера.
        let w: CGFloat = EditorWarpDraw.flagW
        return CGRect(x: x - w / 2, y: SampleEditor.flagY, width: w, height: SampleEditor.flagH)
    }

    static func lanes(_ ctx: GraphicsContext, _ g: EditorGeometry, _ lanes: [[(Float, Float)]], _ c: EditorColors,
                      gains: [Float]? = nil) {
        let top: CGFloat = SampleEditor.top
        let w: CGFloat = g.size.width
        let h: CGFloat = g.size.height
        ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: top)), with: .color(c.track.opacity(0.35)))
        if lanes.isEmpty { return }
        let lh: CGFloat = (h - top) / CGFloat(lanes.count)
        for (k, lane) in lanes.enumerated() {
            let mid: CGFloat = top + lh * CGFloat(k) + lh / 2
            let amp: CGFloat = lh / 2 - 6
            var path = Path()
            let n: Int = lane.count
            for (i, v) in lane.enumerated() {
                let x: CGFloat = CGFloat(i) / CGFloat(max(1, n)) * w
                let scaledAmp = amp * CGFloat(gains?[i] ?? 1)
                let y0: CGFloat = mid - CGFloat(v.1) * scaledAmp
                let y1: CGFloat = mid - CGFloat(v.0) * scaledAmp
                path.addRect(CGRect(x: x, y: y0, width: 1, height: max(1, y1 - y0)))
            }
            ctx.fill(path, with: .color(c.ink))
            ctx.fill(Path(CGRect(x: 0, y: mid, width: w, height: 1)), with: .color(c.line))
            if lanes.count > 1 {
                ctx.draw(Text(k == 0 ? "L" : "R").font(.system(size: 11)).foregroundColor(c.dim),
                         at: CGPoint(x: 12, y: top + lh * CGFloat(k) + 14))
            }
        }
    }

    /// Отрезаемое — затемнено; маркеры обрезки — жёлтые линии с ручками внизу.
    static func trim(_ ctx: GraphicsContext, _ g: EditorGeometry, _ s: EditorSelection, _ c: EditorColors) {
        let top: CGFloat = SampleEditor.top
        let w: CGFloat = g.size.width
        let h: CGFloat = g.size.height
        let hd: CGFloat = SampleEditor.handle
        let xa: CGFloat = g.x(s.a)
        let xb: CGFloat = g.x(s.b)
        if xa > 0 { ctx.fill(Path(CGRect(x: 0, y: top, width: min(w, xa), height: h - top)), with: .color(c.scrim)) }
        if xb < w {
            let x0: CGFloat = max(0, xb)
            ctx.fill(Path(CGRect(x: x0, y: top, width: w - x0, height: h - top)), with: .color(c.scrim))
        }
        for (x, right) in [(xa, false), (xb, true)] {
            if x < -hd || x > w + hd { continue }
            ctx.fill(Path(CGRect(x: x.rounded() - 1, y: top, width: 2, height: h - top)), with: .color(c.accent))
            ctx.fill(Path(CGRect(x: right ? x - hd : x, y: h - hd, width: hd, height: hd)), with: .color(c.accent))
        }
    }

    /// Рисуем ослабление поверх кэша пиков: одно значение огибающей на столбец для всех каналов.
    static func fadeGains(_ view: EditorWindow, columns: Int, fades: SampleFades, frames: Int) -> [Float]? {
        guard !fades.isEmpty, columns > 0 else { return nil }
        let last = Double(max(0, frames - 1))
        let first = view.a * last
        let step = view.span * last / Double(columns)
        return (0..<columns).map { fades.gain(at: first + (Double($0) + 0.5) * step, frames: frames) }
    }

    private static func fadeBoundaryX(_ g: EditorGeometry, frames: Int, length: Int, out: Bool) -> CGFloat {
        let fraction = Double(length) / Double(max(1, frames - 1))
        let x = g.x(out ? 1 - fraction : fraction)
        guard x >= -1, x <= g.size.width + 1 else { return x }
        let inset = min(3, g.size.width / 2)
        return min(g.size.width - inset, max(inset, x))
    }

    /// Вертикальная грань стрелки стоит на границе фейда, острие обращено к полной амплитуде.
    static func fadePoints(_ g: EditorGeometry, _ fades: SampleFades, frames: Int)
        -> [(x: CGFloat, tip: CGFloat, center: CGFloat, out: Bool)] {
        return [false, true].compactMap { out in
            let x = fadeBoundaryX(g, frames: frames, length: out ? fades.fadeOut : fades.fadeIn, out: out)
            guard x >= 0, x <= g.size.width else { return nil }
            let tip = min(g.size.width, max(0, x + (out ? -16 : 16)))
            return (x, tip, (x + tip) / 2, out)
        }
    }

    static func fadeFlags(_ ctx: GraphicsContext, _ g: EditorGeometry, _ fades: SampleFades, frames: Int, _ c: EditorColors) {
        let y = SampleEditor.flagY + 2
        let h = SampleEditor.top - y
        for point in fadePoints(g, fades, frames: frames) {
            var triangle = Path()
            triangle.move(to: CGPoint(x: point.x, y: y))
            triangle.addLine(to: CGPoint(x: point.x, y: SampleEditor.top))
            triangle.addLine(to: CGPoint(x: point.tip, y: y + h / 2))
            triangle.closeSubpath()
            ctx.fill(triangle, with: .color(c.accent))
        }
    }

    static func fadeCurve(_ ctx: GraphicsContext, _ g: EditorGeometry, _ fades: SampleFades, frames: Int, _ c: EditorColors) {
        guard !fades.isEmpty else { return }
        let top = SampleEditor.top
        let bottom = g.size.height - 5
        var wave = ctx
        wave.clip(to: Path(CGRect(x: 0, y: top, width: g.size.width, height: max(0, bottom - top))))
        for out in [false, true] {
            let length = out ? fades.fadeOut : fades.fadeIn
            guard length > 0 else { continue }
            let start = g.x(out ? 1 : 0)
            let end = fadeBoundaryX(g, frames: frames, length: length, out: out)
            let dx = end - start
            var curve = Path()
            curve.move(to: CGPoint(x: start, y: bottom))
            curve.addCurve(to: CGPoint(x: end, y: top),
                           control1: CGPoint(x: start + dx / 3, y: bottom),
                           control2: CGPoint(x: end - dx / 3, y: top))
            var shade = curve
            shade.addLine(to: CGPoint(x: start, y: top))
            shade.closeSubpath()
            wave.fill(shade, with: .color(c.bg.opacity(0.35)))
            wave.stroke(curve, with: .color(c.accent.opacity(0.85)), lineWidth: 1)
        }
    }

    /// Маркеры нарезки: линия и флажок-пятиугольник острием вниз с нотой; тянут или держат — жёлтый, отказ — красный.
    static func flags(_ ctx: GraphicsContext, _ g: EditorGeometry, _ marks: [SliceMark], _ notes: [Int], _ held: Set<Int>,
                      _ refused: Int, _ c: EditorColors) {
        let tipY: CGFloat = SampleEditor.top - 2
        let h: CGFloat = g.size.height
        for (k, m) in marks.enumerated() where k < notes.count {
            let x: CGFloat = g.x(m.at)
            if x < -60 || x > g.size.width + 60 { continue }
            // Метка без ноты — пустой флажок.
            let label: String = m.isFree ? "" : Params.noteName(notes[k])
            let r = flagRect(x, label)
            let col: Color = refused == k ? c.rec : (held.contains(k) ? c.accent : c.ink)
            ctx.fill(Path(CGRect(x: x.rounded(), y: tipY, width: 1, height: h - tipY)), with: .color(col))
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: x + 0.5, y: tipY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
            ctx.fill(p, with: .color(col))
            ctx.draw(Text(label).font(.system(size: 10, weight: .semibold)).foregroundColor(c.bg),
                     at: CGPoint(x: x + 0.5, y: r.midY))
            // Роль куска (случайная нарезка) — мелко справа от линии, под полосой флажков.
            if let role = SliceRhythm.role(m.role) {
                ctx.draw(Text(SliceRhythm.roleNames[role.rawValue]).font(.system(size: 9, weight: .semibold))
                    .foregroundColor(c.dim), at: CGPoint(x: x + 4, y: SampleEditor.top + 8), anchor: .leading)
            }
        }
    }

    static func heads(_ ctx: GraphicsContext, _ g: EditorGeometry, _ heads: [(f: Double, a: Double)], _ c: EditorColors) {
        let top: CGFloat = SampleEditor.top
        for hd in heads {
            let x: CGFloat = g.x(hd.f)
            if x < 0 || x > g.size.width { continue }
            ctx.fill(Path(CGRect(x: x.rounded() - 1, y: top, width: 2, height: g.size.height - top)),
                     with: .color(c.accent.opacity(hd.a)))
        }
    }

    /// Полоса прокрутки (при увеличении): видимая часть сэмпла — жёлтым, у верхнего края.
    static func scrollbar(_ ctx: GraphicsContext, _ g: EditorGeometry, _ c: EditorColors) {
        if g.view.span >= 1 { return }
        let w: CGFloat = g.size.width
        ctx.fill(Path(CGRect(x: 0, y: 1, width: w, height: 3)), with: .color(c.track))
        let x: CGFloat = CGFloat(g.view.a) * w
        ctx.fill(Path(CGRect(x: x, y: 1, width: max(6, CGFloat(g.view.span) * w), height: 3)), with: .color(c.accent))
    }
}
