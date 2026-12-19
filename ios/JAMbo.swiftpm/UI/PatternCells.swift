import Core
import JAMboAudio
import SwiftUI

// Ячейки сетки паттернов: клип (миниатюра страниц клипа, полоса хода), строка (имя, повторы), «+».

/// Ячейка клипа: пустая — фон панели; заполненная — темнее, играющая — светлее и полоса хода внизу;
/// выбранная для правки — жёлтый контур; выделенная рамкой — белый (в светлой теме — чёрный); ожидающая запуска или
/// остановки — мигает; недоступно — вспышка красным.
struct ClipCellView: View {
    let model: AppModel
    let cell: CellRef
    let lifted: Bool
    let target: Bool
    var selected: Bool = false
    var title: String? = nil

    var body: some View {
        let t: Track? = cell.track < model.project.tracks.count ? model.project.tracks[cell.track] : nil
        let filled: Bool = t?.clipFilled(cell.row) ?? false
        let active: Bool = filled && t?.slot == cell.row && !(t?.stopped ?? true)
        let editing: Bool = model.channel == .track && cell.track == model.selectedTrack && cell.row == model.editSlot
        let q: Int = model.live.queued[cell.track]
        let isSlot: Bool = t?.slot == cell.row
        let queued: Bool = q == cell.row || (isSlot && q == Launcher.stop)
        let denied: Bool = model.deniedCell == cell
        let bg: Color = !filled ? theme.panel : (active ? theme.panel2 : theme.panel2.opacity(0.62))
        var outline: Color = editing ? theme.accent : Color.clear
        if selected { outline = theme.text }
        if target { outline = theme.accent }
        if denied { outline = theme.rec }
        return layerStack(alignment: .bottomLeading) {
            if let t = t, filled {
                let rows = ClipThumb.rows(t, cell.row)
                ClipThumb(cells: rows, titleClearance: title == nil ? 0 : 10)
                    .padding(.horizontal, 6).padding(.top, 5).padding(.bottom, 7)
            }
            if active && model.playing { ProgressBar(fraction: progress(t)) }
            // Клип тянут на пустую ячейку — загорается «+» (встанет новый клип).
            if target && !filled { DropPlus() }
        }
        .tile(denied ? theme.rec.opacity(0.35) : bg, radius: 6)
        .overlay(alignment: .topLeading) {
            if let title, filled {
                Text(title)
                    .font(.system(size: 9))
                    .foregroundStyle(theme.dim)
                    .lineLimit(1)
                    .padding(.leading, 7)
                    .padding(.trailing, 6)
                    .padding(.top, 2)
                    .allowsHitTesting(false)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(outline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .opacity(lifted ? 0.35 : 1)
        .modifier(Blink(on: queued && model.playing))
    }

    /// Доля прохода клипа: (тик − начало прохода) mod проход в тиках (со скоростью клипа).
    private func progress(_ t: Track?) -> CGFloat {
        _ = model.live.stepSerial
        guard let t = t, let c = t.clips[cell.row] else { return 0 }
        let tick: Int = model.audio.core.sequencer.clock.read().nextTick - 1
        let len: Int = c.passTicks
        let n: Int = ((tick - model.live.trackStart[cell.track]) % len + len) % len
        return CGFloat(n + 1) / CGFloat(len)
    }
}

/// «+» на пустой ячейке под перетаскиваемым клипом: появляется с пружинкой и мягко пульсирует.
struct DropPlus: View {
    @State private var shown: Bool = false
    @State private var pulse: Bool = false

    var body: some View {
        Image(systemName: "plus")
            .font(.system(size: 22, weight: .bold))
            .foregroundStyle(theme.accent)
            .scaleEffect(shown ? (pulse ? 1.15 : 1) : 0.3)
            .opacity(shown ? 1 : 0)
            .flexibleFrame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.55)) { shown = true }
                withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true).delay(0.25)) { pulse = true }
            }
    }
}

/// Мигание ожидающей ячейки (0,5 с).
struct Blink: ViewModifier {
    let on: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if on {
            TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                let phase: Bool = Int(ctx.date.timeIntervalSinceReferenceDate * 4) % 2 == 0
                content.opacity(phase ? 1 : 0.35)
            }
        } else {
            content
        }
    }
}

/// Жёлтая полоса хода внизу ячейки.
struct ProgressBar: View {
    let fraction: CGFloat

    var body: some View {
        GeometryReader { geo in
            Rectangle().fill(theme.accent).fixedFrame(width: geo.size.width * min(1, max(0, fraction)), height: 3)
                .flexibleFrame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}

/// Миниатюра клипа: его страницы строками (по 16 шагов), по высоте — не меньше 4 строк, по центру.
struct ClipThumb: View {
    let cells: [[ThumbCell]]
    let titleClearance: CGFloat

    static func rows(_ t: Track, _ k: Int) -> [[ThumbCell]] {
        guard let r = t.clipRange(k) else { return [] }
        // Свой паттерн клипа: миниатюра читает его, как открытый.
        var v = t
        v.open = k
        return r.map { ThumbCell.page(v, page: $0) }
    }

    var body: some View {
        let colors = ThumbColors(theme: theme)
        let data = cells
        return Canvas { ctx, size in ClipThumb.draw(ctx, size, data, colors, titleClearance: titleClearance) }
    }

    static func draw(_ ctx: GraphicsContext, _ size: CGSize, _ rows: [[ThumbCell]], _ c: ThumbColors, titleClearance: CGFloat) {
        let n: Int = Params.stepsPerPage
        let units: Int = max(rows.count, 4)
        let cw: CGFloat = size.width / CGFloat(n)
        let rh: CGFloat = size.height / CGFloat(units)
        let top: CGFloat = CGFloat(units - rows.count) / 2 * rh
        let firstCellY = top + rh * 0.12
        // Compress only when the first row would intersect the title, preserving the bottom edge.
        let room = size.height - firstCellY
        let inset = min(room, max(0, titleClearance - firstCellY))
        let scale = room > 0 ? 1 - inset / room : 1
        for (r, row) in rows.enumerated() {
            for (s, cell) in row.enumerated() {
                let y = firstCellY + inset + CGFloat(r) * rh * scale
                let rect = CGRect(x: CGFloat(s) * cw + cw * 0.12, y: y,
                                  width: cw * 0.76, height: rh * 0.76 * scale)
                var color: Color = c.off
                if cell.on { color = c.text } else if cell.tail { color = c.text.opacity(0.45) }
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(cell.outside ? color.opacity(0.2) : color))
            }
        }
    }
}

/// Ячейка строки (колонка над MIX): источник и BPM слева, номер и повторы справа, полоса хода снизу.
/// Строка, выделенная рамкой, — белый контур (в светлой теме — чёрный).
struct SceneCellView: View {
    let model: AppModel
    let row: Int
    var selected: Bool = false

    var body: some View {
        let p: Project = model.project
        let filled: Bool = p.rowFilled(row)
        let playing: Bool = model.playing && model.live.sceneRow == row
        let reps: Int = p.scenes[row].repeats
        let pass: (n: Int, frac: CGFloat) = passInfo()
        let count = "×\(reps)"
        let passLabel = playing ? (p.rowLoop ? "∞" : "\(min(pass.n + 1, reps))/\(reps)") : count
        let scene = p.scenes[row]
        let legacyImport = scene.sourceName == nil && !scene.name.isEmpty &&
            p.tracks.contains { $0.clips[row]?.importedInstrument != nil }
        let name = scene.sourceName ?? (legacyImport ? scene.name : model.session.name)
        let bpm = scene.sourceBPM ?? (legacyImport ? nil : model.session.sourceBPM)
        let bpmText = bpm.flatMap { $0.isFinite ? String(format: "%.0f", $0) : nil } ?? "—"
        let number = p.prevRow && row == AppModel.prevRow ? "PREV" : "\(row + 1)"
        let figureFont = Font.system(size: 10).monospacedDigit()
        return layerStack(alignment: .bottomLeading) {
            HStack(alignment: .top, spacing: 3) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.system(size: 11, weight: .semibold)).lineLimit(2)
                        .truncationMode(.tail).foregroundStyle(filled ? theme.text : theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(bpmText).font(figureFont).foregroundStyle(theme.text)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(number)
                    Spacer(minLength: 0)
                    Text(count)
                }
                .font(figureFont).foregroundStyle(theme.dim)
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name), \(bpmText) BPM, \(p.sceneName(row)), \(passLabel)")
            if playing { ProgressBar(fraction: pass.frac) }
        }
        .framed(filled ? theme.panel2 : theme.panel, line: selected ? theme.text : Color.clear, radius: 6)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .modifier(Blink(on: model.playing && model.live.sceneQueued == row))
    }

    private func passInfo() -> (n: Int, frac: CGFloat) {
        _ = model.live.stepSerial
        let tick: Int = model.audio.core.sequencer.clock.read().nextTick - 1
        let len: Int = max(1, model.live.sceneLen)
        let n: Int = max(0, tick - model.live.sceneStart)
        return (n / len, CGFloat(n % len + 1) / CGFloat(len))
    }
}

/// «+» под последней строкой (в колонке строк).
struct PlusCell: View {

    var body: some View {
        Text("+").font(.system(size: 20)).foregroundStyle(theme.dim)
            .flexibleFrame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.line, lineWidth: 1))
    }
}
