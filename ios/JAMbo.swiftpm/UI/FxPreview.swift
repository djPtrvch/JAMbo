import Core
import SwiftUI

// Картинка FX в окне сэмпла (docs/ai/fx-eq.md «Анимация FX»): пока палец на ручке FX (или ручку FX крутят с MIDI),
// поверх превью сэмпла или синта — картинка её колонки: Reverb, Delay, Drive, Duck. Раскладка и поле — как у окна
// синта (SynthInfo): заголовок, поле 64×64 (до 144 pt, элементы в 4…60 × 6…58, как у иконок ударных), линии вдвое тоньше иконок. Неподвижна,
// меняется только от ручек (кроме точки Duck); под полем — четыре ручки колонки «подпись · значение», как у движков. Цвета — как у иконок движков: звук — icon, второстепенное (контуры DECAY,
// чистый синус Drive, огибающая фильтра) — icon2. Геометрия — FxPicture (Core).

struct FxPreview: View {
    let model: AppModel

    static let titles: [String] = ["REVERB", "DELAY", "DRIVE", "DUCK"]

    var body: some View {
        let col: Int = min(3, max(0, model.fxPicCol))
        return verticalStack(alignment: .leading, spacing: 4) {
            header(col)
                .padding(.top, 6)
            // Поле — на том же месте, что иконка движка: под ним строки ручек, как в окне синта.
            verticalStack(alignment: .leading, spacing: 8) {
                layerStack {
                    picture(col)
                    if col < 3 {
                        let highCut = col == 2 ? FxPicture.driveHighCut(model.fxShown("od.tone")) : nil
                        FxCutPic(cut: highCut ?? cut(col), other: col == 2 ? cut(col) : nil).equatable()
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .flexibleFrame(maxWidth: .infinity, maxHeight: 144)
                .offset(y: 3)
                rows(col)
                    .padding(.top, 14)
            }
            .padding(.horizontal, 6)
            .flexibleFrame(maxHeight: .infinity)
        }
        .padding(8)
        .tile(theme.panel)
        .allowsHitTesting(false)
    }

    /// Под картинкой — четыре ручки её колонки «подпись · значение», как строки ручек окна синта.
    private func rows(_ col: Int) -> some View {
        verticalStack(alignment: .leading, spacing: 8) {
            ForEach(0..<4, id: \.self) { r in
                let p: ParamDef = model.fxParam(r * 4 + col)
                let value = p.format(model.fxShown(p.id)).replacingOccurrences(of: "\n", with: " ")
                Text("\(p.label) · \(value)")
                    .font(.system(size: 11))
                    .tracking(0.44)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
            }
        }
    }

    private func header(_ col: Int) -> some View {
        horizontalStack(spacing: 4) {
            Text(FxPreview.titles[col])
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(theme.text)
            Spacer(minLength: 4)
            if col == 3 {
                Text(sourceName)
                    .font(.system(size: 11))
                    .tracking(0.44)
                    .foregroundStyle(theme.text)
            }
        }
        .lineLimit(1)
    }

    /// Источник Duck — имя дорожки, как на ручке SOURCE.
    private var sourceName: String {
        let i: Int = Int(model.fxShown("sc.source").rounded())
        let tracks = model.project.tracks
        return i >= 0 && i < tracks.count ? tracks[i].name : ""
    }

    @ViewBuilder
    private func picture(_ col: Int) -> some View {
        let m: AppModel = model
        switch col {
        case 0:
            FxReverbPic(r: FxPicture.reverb(size: m.fxShown("rev.size"), decay: m.fxShown("rev.decay"),
                                            tone: m.fxShown("rev.tone")))
                .equatable()
        case 1:
            FxDelayPic(echoes: FxPicture.delayEchoes(time: m.fxShown("dly.time"), synced: m.delaySynced,
                                                     feedback: m.fxShown("dly.feedback")),
                       spread: m.fxShown("dly.spread") / 100)
                .equatable()
        case 2:
            FxDrivePic(type: Int(m.fxShown("od.type").rounded()), drive: m.fxShown("od.drive"))
                .equatable()
        default:
            FxDuckPic(d: FxPicture.duck(attack: m.fxShown("sc.attack"), release: m.fxShown("sc.release"),
                                        curve: m.fxShown("sc.curve")))
        }
    }

    private func cut(_ col: Int) -> FxPicture.Cut? {
        switch col {
        case 0: return FxPicture.reverbCut(model.fxShown("rev.hpf"))
        case 1: return FxPicture.delayCut(model.fxShown("dly.filter"))
        default: return FxPicture.driveCut(model.fxShown("od.lowcut"))
        }
    }
}

/// Поле 64×64 по центру холста (как SynthIcon.draw): дальше рисуется в единицах поля.
enum FxField {
    static let size: CGFloat = 64
    /// Линии — вдвое тоньше линий иконок движков (решение пользователя).
    static let stroke: CGFloat = 0.7
    static let x0: CGFloat = 4
    static let x1: CGFloat = 60
    static let top: CGFloat = 6
    static let bottom: CGFloat = 58

    static func begin(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let side: CGFloat = min(size.width, size.height)
        ctx.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
        ctx.scaleBy(x: side / FxField.size, y: side / FxField.size)
    }
}

/// Огибающая фильтра поверх картинки (частота слева направо, лог 20 Гц — 20 кГц; 0 dB — верх поля, −30 dB — низ):
/// отрезанное — серая полупрозрачная заливка над кривой, без линии (8.11, решение пользователя). Без среза — ничего.
struct FxCutPic: View, Equatable {
    let cut: FxPicture.Cut?

    let other: FxPicture.Cut?

    static func == (a: FxCutPic, b: FxCutPic) -> Bool { return a.cut == b.cut && a.other == b.other }

    var body: some View {
        let ink2: Color = theme.icon2
        let cut: FxPicture.Cut? = self.cut
        return Canvas { ctx, size in
            guard let c = cut else { return }
            FxField.begin(&ctx, size)
            let pts = FxPicture.cutEnvelope(c, also: other)
            var line = Path()
            for (i, p) in pts.enumerated() {
                let pt = CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
                if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
            }
            var area: Path = line
            area.addLine(to: CGPoint(x: FxField.x1, y: FxField.top))
            area.addLine(to: CGPoint(x: FxField.x0, y: FxField.top))
            area.closeSubpath()
            // Только заливка, без линии среза (8.11, решение пользователя: линия читалась как обводка).
            ctx.fill(area, with: .color(ink2.opacity(0.45)))
        }
    }
}

/// Reverb: полупрозрачный куб (изометрия), вокруг — контуры DECAY.
struct FxReverbPic: View, Equatable {
    let r: FxPicture.Reverb

    static func == (a: FxReverbPic, b: FxReverbPic) -> Bool { return a.r == b.r }

    var body: some View {
        let ink: Color = theme.icon
        let ink2: Color = theme.icon2
        let r: FxPicture.Reverb = self.r
        return Canvas { ctx, size in
            FxField.begin(&ctx, size)
            let c = CGPoint(x: 32, y: 32)
            // Радиус силуэта 8…17,6; контуры DECAY — до 6, шаг 0,6…1,7, крайний не дальше 27,7 (поле 4…60).
            let s: CGFloat = 32 * CGFloat(r.size)
            if r.contours > 0 {
                for k in 1...r.contours {
                    let rad: CGFloat = s + CGFloat(k) * CGFloat(r.spread) * 10.5
                    let a: Double = 1 - Double(k) / Double(r.contours + 1)
                    ctx.stroke(FxReverbPic.hexagon(c, rad), with: .color(ink2.opacity(a)), lineWidth: FxField.stroke * 0.7)
                }
            }
            FxReverbPic.cube(ctx, c, s, r.fill, ink)
        }
    }

    /// Вершина силуэта k (0 — верх, по часовой через 60°).
    static func corner(_ c: CGPoint, _ rad: CGFloat, _ k: Int) -> CGPoint {
        let a: Double = (Double(k) * 60 - 90) * Double.pi / 180
        return CGPoint(x: c.x + rad * CGFloat(cos(a)), y: c.y + rad * CGFloat(sin(a)))
    }

    static func hexagon(_ c: CGPoint, _ rad: CGFloat) -> Path {
        var p = Path()
        p.move(to: corner(c, rad, 0))
        for k in 1..<6 { p.addLine(to: corner(c, rad, k)) }
        p.closeSubpath()
        return p
    }

    /// Грани: верх (светлее), правая и левая (темнее), рёбра — линией.
    static func cube(_ ctx: GraphicsContext, _ c: CGPoint, _ s: CGFloat, _ fill: Double, _ ink: Color) {
        let h: [CGPoint] = (0..<6).map { corner(c, s, $0) }
        let faces: [([CGPoint], Double)] = [
            ([h[5], h[0], h[1], c], 1.0),
            ([c, h[1], h[2], h[3]], 0.7),
            ([h[5], c, h[3], h[4]], 0.45),
        ]
        for (pts, k) in faces {
            var p = Path()
            p.addLines(pts)
            p.closeSubpath()
            ctx.fill(p, with: .color(ink.opacity(fill * k)))
            ctx.stroke(p, with: .color(ink.opacity(0.9)), style: StrokeStyle(lineWidth: FxField.stroke, lineJoin: .round))
        }
    }
}

/// Delay: повторы — белые линии сплошным цветом (ниже и тусклее по FEEDBACK); SPREAD сдвигает их попеременно вверх (L)
/// и вниз (R).
struct FxDelayPic: View, Equatable {
    let echoes: [FxPicture.Echo]
    let spread: Double

    static func == (a: FxDelayPic, b: FxDelayPic) -> Bool { return a.spread == b.spread && a.echoes == b.echoes }

    var body: some View {
        let ink: Color = theme.icon
        let bg: Color = theme.panel
        let echoes: [FxPicture.Echo] = self.echoes
        let spread: Double = self.spread
        return Canvas { ctx, size in
            FxField.begin(&ctx, size)
            let mid: CGFloat = 32
            let bw: CGFloat = FxField.stroke * 1.7
            // Первый повтор — у левого края поля, дальше шаг TIME, линия полной высоты — 40 (12…52); сдвиг SPREAD — до ±6
            // (поле 6…58).
            let first: CGFloat = CGFloat(echoes.first?.x ?? 0)
            let x0: CGFloat = FxField.x0 + bw / 2
            let w: CGFloat = FxField.x1 - FxField.x0 - bw
            let full: CGFloat = 40
            for e in echoes {
                let x: CGFloat = x0 + w * (CGFloat(e.x) - first)
                let hh: CGFloat = full * CGFloat(e.h)
                // Одна линия сплошным цветом (тусклее — ближе к фону); SPREAD сдвигает её вверх (L) или вниз (R).
                let dy: CGFloat = CGFloat(e.side) * CGFloat(spread) * 6
                let r = CGRect(x: x - bw / 2, y: mid - hh / 2 + dy, width: bw, height: hh)
                ctx.fill(Path(roundedRect: r, cornerRadius: bw / 2), with: .color(ink.mix(with: bg, by: 1 - e.a)))
            }
        }
    }
}

/// Drive: волна через TYPE и AMOUNT поверх чистого синуса. Срезы показаны отдельной огибающей.
struct FxDrivePic: View, Equatable {
    let type: Int
    let drive: Double

    static func == (a: FxDrivePic, b: FxDrivePic) -> Bool {
        return a.type == b.type && a.drive == b.drive
    }

    var body: some View {
        let ink: Color = theme.icon
        let ink2: Color = theme.icon2
        let wave: [Double] = FxPicture.driveWave(type: type, drive: drive)
        let clean: [Double] = FxPicture.cleanWave(FxPicture.drivePoints)
        let stepped: Bool = type >= 5
        return Canvas { ctx, size in
            FxField.begin(&ctx, size)
            let line: Path = FxDrivePic.curve(wave, stepped)
            ctx.stroke(FxDrivePic.curve(clean, false), with: .color(ink2), lineWidth: FxField.stroke * 0.7)
            ctx.stroke(line, with: .color(ink),
                       style: StrokeStyle(lineWidth: FxField.stroke, lineJoin: .round))
        }
    }

    /// Кривая по отсчётам в поле: x 4…60, середина 32, ±26 (6…58); CRUSH — ступенями.
    static func curve(_ v: [Double], _ stepped: Bool) -> Path {
        var p = Path()
        let n: Int = v.count - 1
        if n < 1 { return p }
        let amp: CGFloat = 26
        let dx: CGFloat = (FxField.x1 - FxField.x0) / CGFloat(n)
        p.move(to: CGPoint(x: FxField.x0, y: 32 - CGFloat(v[0]) * amp))
        for i in 1...n {
            let x: CGFloat = FxField.x0 + CGFloat(i) * dx
            if stepped { p.addLine(to: CGPoint(x: x, y: 32 - CGFloat(v[i - 1]) * amp)) }
            p.addLine(to: CGPoint(x: x, y: 32 - CGFloat(v[i]) * amp))
        }
        return p
    }
}

/// Duck: огибающая громкости (вверху — 0 dB), по ней бежит точка.
struct FxDuckPic: View {
    let d: FxPicture.Duck

    var body: some View {
        FrameTimeline(fps: 60) { tl in
            FxDuckFrame(d: d, dot: FxPicture.duckDot(tl.date.timeIntervalSinceReferenceDate))
        }
    }
}

struct FxDuckFrame: View {
    let d: FxPicture.Duck
    let dot: Double

    var body: some View {
        let ink: Color = theme.icon
        let d: FxPicture.Duck = self.d
        let dot: Double = self.dot
        return Canvas { ctx, size in
            FxField.begin(&ctx, size)
            let w: CGFloat = FxField.x1 - FxField.x0
            let hh: CGFloat = FxField.bottom - FxField.top
            var line = Path()
            line.move(to: CGPoint(x: FxField.x0, y: FxField.top))
            line.addLine(to: CGPoint(x: FxField.x0 + w * CGFloat(d.a0), y: FxField.top))
            for (from, to) in [(d.a0, d.a1), (d.a1, d.r1)] {
                for i in 1...64 {
                    let x = i == 64 ? to : from + (to - from) * Double(i) / 64
                    let y = FxField.top + hh * CGFloat(1 - FxPicture.duckVolume(d, x))
                    line.addLine(to: CGPoint(x: FxField.x0 + w * CGFloat(x), y: y))
                }
            }
            line.addLine(to: CGPoint(x: FxField.x1, y: FxField.top))
            var area: Path = line
            area.addLine(to: CGPoint(x: FxField.x1, y: FxField.bottom))
            area.addLine(to: CGPoint(x: FxField.x0, y: FxField.bottom))
            area.closeSubpath()
            ctx.fill(area, with: .color(ink.opacity(0.18)))
            ctx.stroke(line, with: .color(ink.opacity(0.9)), style: StrokeStyle(lineWidth: FxField.stroke, lineJoin: .round))
            let px: CGFloat = FxField.x0 + w * CGFloat(dot)
            let py: CGFloat = FxField.top + hh * CGFloat(1 - FxPicture.duckVolume(d, dot))
            ctx.fill(Path(ellipseIn: CGRect(x: px - 1.7, y: py - 1.7, width: 3.4, height: 3.4)), with: .color(ink))
        }
    }
}
