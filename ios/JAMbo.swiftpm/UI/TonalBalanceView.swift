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
        guard scope.tonalReady.load() != 0 else { return }
        let end = scope.gonioR.framesWritten
        guard end != seen else { return }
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
    private var title: String { fine ? "TONAL BALANCE · FINE" : "TONAL BALANCE · BROAD" }

    var body: some View {
        let mix = model.tonalBalance.mix
        let ref = model.project.arrange.ref?.tonalProfile
        let profile = ref?.hasRanges == true ? ref : nil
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
        return g.minY + g.height * CGFloat(value / TonalBalance.floorDB)
    }

    private func drawGrid(_ ctx: GraphicsContext, _ size: CGSize) {
        let g = graph(size)
        label(ctx, title, at: CGPoint(x: g.midX, y: 9))
        var grid = Path()
        for db: Float in [0, -20, -40, -60] {
            let py = y(db, g)
            grid.move(to: CGPoint(x: g.minX, y: py))
            grid.addLine(to: CGPoint(x: g.maxX, y: py))
        }
        if fine {
            let ticks: [(Double, String)] = [(20, "20"), (100, "100"), (1_000, "1k"), (10_000, "10k"), (20_000, "20k")]
            for (hz, name) in ticks {
                let x = g.minX + g.width * CGFloat(TonalBalance.position(at: hz))
                grid.move(to: CGPoint(x: x, y: g.minY))
                grid.addLine(to: CGPoint(x: x, y: g.maxY))
                let anchor: UnitPoint = hz == 20 ? .leading : (hz == 20_000 ? .trailing : .center)
                label(ctx, name, at: CGPoint(x: x, y: g.maxY + 8), anchor: anchor)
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
        ctx.stroke(grid, with: .color(theme.gridStrong.opacity(0.7)), lineWidth: 0.5)
    }

    private func label(_ ctx: GraphicsContext, _ text: String, at point: CGPoint, anchor: UnitPoint = .center) {
        ctx.draw(Text(text).font(.system(size: 9, weight: .semibold)).foregroundStyle(theme.dim),
                 at: point, anchor: anchor)
    }

    private func band(_ i: Int, _ g: CGRect) -> CGRect {
        let width = g.width / 4
        return CGRect(x: g.minX + CGFloat(i) * width + width * 0.12, y: g.minY,
                      width: width * 0.76, height: g.height)
    }

    private func finePoint(_ values: [Float], _ i: Int, _ g: CGRect) -> CGPoint {
        let fraction = CGFloat(i) / CGFloat(TonalBalance.fineCount - 1)
        return CGPoint(x: g.minX + g.width * fraction, y: y(values[i + 4], g))
    }

    private func drawTarget(_ ctx: GraphicsContext, _ size: CGSize, _ profile: TonalProfile) {
        let g = graph(size)
        var path = Path()
        if fine {
            path.move(to: finePoint(profile.upper, 0, g))
            for i in 1..<TonalBalance.fineCount { path.addLine(to: finePoint(profile.upper, i, g)) }
            for i in (0..<TonalBalance.fineCount).reversed() { path.addLine(to: finePoint(profile.lower, i, g)) }
            path.closeSubpath()
        } else {
            for i in 0..<4 {
                let b = band(i, g)
                let top = y(profile.upper[i], g)
                let bottom = y(profile.lower[i], g)
                path.addRect(CGRect(x: b.minX, y: min(top, g.maxY - 1), width: b.width, height: max(1, bottom - top)))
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
            path.move(to: finePoint(values, 0, g))
            for i in 1..<TonalBalance.fineCount { path.addLine(to: finePoint(values, i, g)) }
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
