import Core
import SwiftUI

/// Окно CHORD (долгое нажатие на CHORD; решения пользователя 3.11): типы аккорда, на ударной дорожке — стили ритма
/// (тап — выбор, окно закрывается), в режиме ARP — направление, OCTAVES, RATE и LATCH (окно остаётся). Все три — от левого
/// нижнего угла первой клавиши до верха строки дорожек, кнопки квадратные, одного размера (3 ряда); закрывается
/// тапом мимо.
struct ChordMenu: View {
    let model: AppModel
    let layout: Layout
    let screen: CGSize

    var body: some View {
        let m: ChordMenuMetrics = ChordMenuMetrics(model: model, layout: layout, screen: screen)
        let arp: Bool = model.arpMode
        let width: CGFloat = arp ? m.arpWidth : (model.partColumnShown ? m.partWidth : m.width)
        return layerStack(alignment: .bottomLeading) {
            Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { model.chordMenuOpen = false }
            content(m, arp)
                .padding(ChordMenuMetrics.pad)
                .fixedFrame(width: width, height: m.height, alignment: .topLeading)
                .menuBox()
                .padding(.leading, m.x)
                .padding(.bottom, m.bottom)
        }
        .fixedFrame(width: screen.width, height: screen.height, alignment: .bottomLeading)
    }

    private func content(_ m: ChordMenuMetrics, _ arp: Bool) -> AnyView {
        if arp {
            return AnyView(horizontalStack(alignment: .top, spacing: ChordMenuMetrics.section) {
                ArpWindowColumn(model: model, title: "DIRECTION", m: m, cols: 2, kind: 0)
                ArpWindowColumn(model: model, title: "OCTAVES", m: m, cols: 1, kind: 2)
                ArpWindowColumn(model: model, title: "RATE", m: m, cols: 2, kind: 1)
            })
        }
        let title: String = model.styleTrack ? "STYLE" : "CHORD"
        let chords = verticalStack(alignment: .leading, spacing: ChordMenuMetrics.gap) {
            FieldLabel(title: title).fixedFrame(height: ChordMenuMetrics.head, alignment: .bottomLeading)
            types(m.rowH)
        }
        if !model.partColumnShown { return AnyView(chords) }
        return AnyView(horizontalStack(alignment: .top, spacing: ChordMenuMetrics.section) {
            chords
            parts(m.rowH)
        })
    }

    /// SHOW PART TYPE: раздел PART — BASS, LEAD, PAD столбцом; горит тип партии дорожки (выбранный или свой).
    private func parts(_ rowH: CGFloat) -> some View {
        let cur: Int = MelodyRhythm.partIndex(model.melodyRole) ?? -1
        let names: [String] = MelodyRhythm.partNames
        return verticalStack(alignment: .leading, spacing: ChordMenuMetrics.gap) {
            FieldLabel(title: "PART").fixedFrame(height: ChordMenuMetrics.head, alignment: .bottomLeading)
            ForEach(0..<names.count, id: \.self) { k in
                InkButton(title: names[k], active: k == cur, height: rowH) { model.choosePartType(k) }
                    .fixedFrame(width: rowH)
            }
        }
    }

    /// Ударная дорожка — стили ритма, иначе — типы аккорда (CHORD TYPE 1…6).
    private func types(_ rowH: CGFloat) -> some View {
        let cols: [GridItem] = Array(repeating: GridItem(.fixed(rowH), spacing: ChordMenuMetrics.gap), count: 2)
        let names: [String] = model.chordTypeNames
        let cur: Int = model.chordTypeIndex
        return LazyVGrid(columns: cols, alignment: .leading, spacing: ChordMenuMetrics.gap) {
            ForEach(0..<names.count, id: \.self) { c in
                InkButton(title: names[c], active: c == cur, height: rowH) {
                    if model.midiLearn.on {
                        model.learnTap(.button("CHORD TYPE \(c + 1)"))
                    } else {
                        model.chooseChordType(c)
                        model.chordMenuOpen = false
                    }
                }
                .midiMarks(model, [.button("CHORD TYPE \(c + 1)")])
            }
        }
    }
}

/// Размеры окна CHORD: высота — от низа клавиш до верха строки дорожек; ряд кнопок — треть остатка после подписи.
struct ChordMenuMetrics {
    static let pad: CGFloat = 10
    static let gap: CGFloat = 6
    static let head: CGFloat = 14
    static let section: CGFloat = 14
    let x: CGFloat
    let bottom: CGFloat
    let height: CGFloat
    let rowH: CGFloat
    /// Окно аккордов и стилей (2 столбца) и сторона квадратной кнопки.
    let width: CGFloat
    let colW: CGFloat
    /// Окно аккордов с разделом PART (SHOW PART TYPE): ещё столбец через промежуток разделов.
    let partWidth: CGFloat
    /// Окно ARP: 5 столбцов (направления 2, OCTAVES 1, RATE 2 и LATCH) с промежутками между разделами.
    let arpWidth: CGFloat

    init(model: AppModel, layout: Layout, screen: CGSize) {
        let keys: CGRect = model.keysFrame
        let tracks: CGRect = model.tracksFrame
        x = keys.width > 0 ? keys.minX : 12 + layout.step + Layout.stepGap
        bottom = keys.height > 0 ? max(0, screen.height - keys.maxY) : 8
        let top: CGFloat = tracks.height > 0 ? tracks.minY : screen.height - 240
        let low: CGFloat = keys.height > 0 ? keys.maxY : screen.height - 8
        height = max(160, low - top)
        let inner: CGFloat = height - 2 * ChordMenuMetrics.pad - ChordMenuMetrics.head - 3 * ChordMenuMetrics.gap
        rowH = max(28, inner / 3)
        // Кнопки квадратные (решение пользователя): сторона — высота ряда.
        colW = rowH
        width = 2 * rowH + ChordMenuMetrics.gap + 2 * ChordMenuMetrics.pad
        partWidth = width + ChordMenuMetrics.section + rowH
        let cols: CGFloat = 5 * colW + 2 * ChordMenuMetrics.gap + 2 * ChordMenuMetrics.section
        arpWidth = cols + 2 * ChordMenuMetrics.pad
    }
}

/// Раздел окна ARP: подпись и кнопки столбцами (kind 0 — направления, 1 — RATE, 2 — OCTAVES; окно не закрывается).
struct ArpWindowColumn: View {
    let model: AppModel
    let title: String
    let m: ChordMenuMetrics
    let cols: Int
    let kind: Int

    var body: some View {
        let names: [String] = ArpWindowColumn.names(kind)
        let cur: Int = ArpWindowColumn.current(model.track.arp, kind)
        let grid: [GridItem] = Array(repeating: GridItem(.fixed(m.colW), spacing: ChordMenuMetrics.gap), count: cols)
        let w: CGFloat = CGFloat(cols) * m.colW + CGFloat(cols - 1) * ChordMenuMetrics.gap
        return verticalStack(alignment: .leading, spacing: ChordMenuMetrics.gap) {
            FieldLabel(title: title).fixedFrame(height: ChordMenuMetrics.head, alignment: .bottomLeading)
            LazyVGrid(columns: grid, alignment: .leading, spacing: ChordMenuMetrics.gap) {
                ForEach(0..<names.count, id: \.self) { i in
                    button(names, i, cur)
                }
                // RATE: в свободной шестой ячейке (справа внизу) — LATCH.
                if kind == 1 { LatchButton(model: model, side: m.rowH) }
            }
        }
        .fixedFrame(width: w, alignment: .topLeading)
    }

    private func button(_ names: [String], _ i: Int, _ cur: Int) -> AnyView {
        if kind == 0 {
            return AnyView(InkButton(title: names[i], active: i == cur, height: m.rowH) {
                if model.midiLearn.on { model.learnTap(.button("CHORD TYPE \(i + 1)")) } else { model.setArpDir(i) }
            }
            .midiMarks(model, [.button("CHORD TYPE \(i + 1)")]))
        }
        return AnyView(InkButton(title: names[i], active: i == cur, height: m.rowH) {
            if kind == 1 { model.setArpRate(i) } else { model.setArpOctaves(i + 1) }
        })
    }

    static func names(_ kind: Int) -> [String] {
        if kind == 0 { return Arp.dirs }
        if kind == 1 { return Arp.rates }
        return (1...Arp.maxOctaves).map { "\($0)" }
    }

    static func current(_ a: TrackArp, _ kind: Int) -> Int {
        if kind == 0 { return a.dir }
        if kind == 1 { return a.rate }
        return a.octaves - 1
    }
}

/// LATCH в окне ARP: обычное начертание; включён — белый (в светлой теме — чёрный), как зажатая SHIFT; не жёлтый.
struct LatchButton: View {
    let model: AppModel
    let side: CGFloat

    var body: some View {
        let on: Bool = model.track.arp.latch
        return Button(action: { model.setArpLatch(!on) }) {
            Text("LATCH")
                .font(.system(size: 13))
                .foregroundStyle(on ? theme.bg : theme.text)
                .flexibleFrame(maxWidth: .infinity, minHeight: side)
                .background(on ? theme.text : theme.panel, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}
