import Core
import Observation
import SwiftUI

@Observable
final class TonalBalanceState {
    var fine = false
    var showScope = false
    private(set) var mix: [Float]?
    @ObservationIgnored private var analyzer: TonalBalance?
    @ObservationIgnored private var seen = 0

    func tick(_ scope: MasterScope) {
        let end = scope.tonalEnd
        guard end != 0, end != seen else { return }
        let elapsed = min(0.2, Double(end - seen) / AudioCore.sampleRate)
        seen = end
        if analyzer == nil { analyzer = TonalBalance() }
        mix = analyzer?.read(scope, end: end, elapsed: elapsed)
    }

    func reset() {
        analyzer = nil
        mix = nil
    }
}

struct TonalBalanceView: View {
    let model: AppModel
    let master: Bool
    @Environment(\.scenePhase) private var scenePhase

    private var fine: Bool { model.tonalBalance.fine }
    private var title: String { fine ? "FINE" : "BROAD" }

    var body: some View {
        let mix = model.tonalBalance.mix
        let ref = model.project.arrange.ref?.tonalProfile
        let hasRanges = fine ? ref?.hasRanges : ref?.hasBroadRanges
        let profile = hasRanges == true ? ref : nil
        ZStack {
            Canvas { ctx, size in drawGrid(ctx, size) }
            if let profile {
                Canvas { ctx, size in drawTarget(ctx, size, profile) }
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
            Canvas { ctx, size in
                if let mix { drawMix(ctx, size, mix) }
            }
        }
        .animation(.easeIn(duration: 0.35), value: profile)
        .background(theme.panel, in: RoundedRectangle(cornerRadius: Layout.radius))
        .clipShape(RoundedRectangle(cornerRadius: Layout.radius))
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
        .task(id: scenePhase) { @MainActor in
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                model.tonalBalance.tick(model.audio.core.master.scope)
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func toggle() {
        if master {
            model.tonalBalance.showScope = true
        } else {
            model.tonalBalance.fine.toggle()
        }
    }

    private func graph(_ size: CGSize) -> CGRect {
        CGRect(x: 8, y: 19, width: max(0, size.width - 16), height: max(0, size.height - 35))
    }

    private func y(_ db: Float, _ g: CGRect) -> CGFloat {
        let value = min(0, max(TonalBalance.floorDB, db))
        // Штрих и минимальная высота зоны помещаются и у крайних значений.
        let inset = min(2, g.height / 2)
        return g.minY + inset + (g.height - 2 * inset) * CGFloat(value / TonalBalance.floorDB)
    }

    private func drawGrid(_ ctx: GraphicsContext, _ size: CGSize) {
        let g = graph(size)
        label(ctx, title, at: CGPoint(x: g.midX, y: 9))
        var grid = Path()
        if fine {
            for i in 1...2 {
                let y = g.minY + g.height * CGFloat(i) / 3
                grid.move(to: CGPoint(x: g.minX, y: y))
                grid.addLine(to: CGPoint(x: g.maxX, y: y))
            }
            let ticks: [(Double, String)] = [(20, "20"), (100, "100"), (1_000, "1k"), (10_000, "10k")]
            for (hz, name) in ticks {
                let x = g.minX + g.width * CGFloat(TonalBalance.position(at: hz))
                label(ctx, name, at: CGPoint(x: x, y: g.maxY + 8), anchor: hz == 20 ? .leading : .center)
            }
        } else {
            for (i, name) in ["LOW", "LOW MID", "HIGH MID", "HIGH"].enumerated() {
                let x = g.minX + g.width * CGFloat(i) / 4
                if i > 0 {
                    grid.move(to: CGPoint(x: x, y: g.minY))
                    grid.addLine(to: CGPoint(x: x, y: g.maxY))
                }
                label(ctx, name, at: CGPoint(x: x + g.width / 8, y: g.maxY + 8))
            }
        }
        ctx.stroke(grid, with: .color(theme.grid), lineWidth: 1)
    }

    private func label(_ ctx: GraphicsContext, _ text: String, at point: CGPoint, anchor: UnitPoint = .center) {
        ctx.draw(Text(text).font(.system(size: 9)).foregroundColor(theme.dim),
                 at: point, anchor: anchor)
    }

    private func band(_ i: Int, _ g: CGRect) -> CGRect {
        let width = g.width / 4
        return CGRect(x: g.minX + CGFloat(i) * width + width * 0.12, y: g.minY,
                      width: width * 0.76, height: g.height)
    }

    private func fineCurve(_ values: [Float], _ g: CGRect) -> FineCurve {
        FineCurve((0..<TonalBalance.fineCount).map { y(values[$0 + 4], g) })
    }

    private func drawTarget(_ ctx: GraphicsContext, _ size: CGSize, _ profile: TonalProfile) {
        let g = graph(size)
        var path = Path()
        if fine {
            var upper = fineCurve(profile.upper, g)
            var lower = fineCurve(profile.lower, g)
            upper.limitGap(to: &lower)
            upper.append(to: &path, from: g.minX, width: g.width)
            lower.append(to: &path, from: g.minX, width: g.width, reversed: true)
            path.closeSubpath()
        } else {
            for i in 0..<4 {
                let b = band(i, g)
                let top = y(profile.upper[i], g)
                let bottom = y(profile.lower[i], g)
                let height = max(1, bottom - top)
                path.addRect(CGRect(x: b.minX, y: (top + bottom - height) / 2, width: b.width, height: height))
            }
        }
        let gray = Color.gray.opacity(0.55)
        ctx.fill(path, with: .color(gray))
        if fine { ctx.stroke(path, with: .color(gray), lineWidth: 1) }
    }

    private func drawMix(_ ctx: GraphicsContext, _ size: CGSize, _ values: [Float]) {
        let g = graph(size)
        var path = Path()
        if fine {
            fineCurve(values, g).append(to: &path, from: g.minX, width: g.width)
        } else {
            for i in 0..<4 {
                let b = band(i, g)
                let py = y(values[i], g)
                path.move(to: CGPoint(x: b.minX, y: py))
                path.addLine(to: CGPoint(x: b.maxX, y: py))
            }
        }
        ctx.stroke(path, with: .color(theme.accent), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
    }
}

/// Кубическая интерполяция между равноотстоящими точками логарифмической шкалы.
private struct FineCurve {
    let levels: [CGFloat]
    private var offsets: [CGFloat]

    init(_ levels: [CGFloat]) {
        self.levels = levels
        offsets = levels.indices.map { i in
            let before = levels[i] - levels[max(0, i - 1)]
            let after = levels[min(i + 1, levels.count - 1)] - levels[i]
            if before > 0 && after > 0 { return min(before, after) / 3 }
            if before < 0 && after < 0 { return max(before, after) / 3 }
            return 0
        }
    }

    /// Ограничиваем разницу касательных так, чтобы контрольные точки обеих границ сохраняли порядок.
    mutating func limitGap(to lower: inout FineCurve) {
        for i in levels.indices {
            let gap = max(0, lower.levels[i] - levels[i])
            let delta = abs(lower.offsets[i] - offsets[i])
            if delta > gap {
                let factor = gap / delta
                offsets[i] *= factor
                lower.offsets[i] *= factor
            }
        }
    }

    func append(to path: inout Path, from x: CGFloat, width: CGFloat, reversed: Bool = false) {
        let last = levels.count - 1
        let step = width / CGFloat(last)
        let direction: CGFloat = reversed ? -1 : 1
        let start = reversed ? last : 0
        let first = CGPoint(x: x + CGFloat(start) * step, y: levels[start])
        if reversed { path.addLine(to: first) } else { path.move(to: first) }
        for k in 0..<last {
            let i = reversed ? last - k : k
            let j = reversed ? i - 1 : i + 1
            let a = x + CGFloat(i) * step
            let b = x + CGFloat(j) * step
            path.addCurve(to: CGPoint(x: b, y: levels[j]),
                          control1: CGPoint(x: a + direction * step / 3, y: levels[i] + direction * offsets[i]),
                          control2: CGPoint(x: b - direction * step / 3, y: levels[j] - direction * offsets[j]))
        }
    }
}
