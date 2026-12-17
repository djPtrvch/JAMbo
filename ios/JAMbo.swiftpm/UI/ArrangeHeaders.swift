import Core
import SwiftUI

/// Заголовки дорожек аранжировщика (S15c): по строке на дорожку, прокрутка и высота — как у таймлайна. Двойной тап —
/// меню дорожки (COPY, PASTE, DUPLICATE, цвет).
struct ArrHeaders: View {
    let model: AppModel

    var body: some View {
        let p: Project = model.project
        let port: ArrPort = model.arrPort
        return GeometryReader { geo in
            let m = ArrMetrics(size: CGSize(width: geo.size.width, height: geo.size.height), port: port,
                               tracks: p.tracks.count, end: model.arrViewEnd, expanded: model.settings.arrangeExpanded,
                           inset: model.arrInset, ref: model.arrRefShown)
            layerStack(alignment: .topLeading) {
                layerStack(alignment: .topLeading) {
                    // Все строки — одним столбцом с одним сдвигом (прокрутка — без отставания строк от таймлайна).
                    verticalStack(spacing: ArrMetrics.gap) {
                        ForEach(0..<p.tracks.count, id: \.self) { t in
                            ArrHeaderRow(model: model, index: t, rowH: m.rowH)
                                .fixedFrame(width: geo.size.width, height: m.rowH)
                                .allowsHitTesting(m.tappable(m.rowY(t)))
                        }
                    }
                    .offset(x: 0, y: m.rowY(0))
                    .transaction { $0.animation = nil }
                }
                .fixedFrame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                // Строки — только под линейкой таймлайна (и строкой REF) и в пределах окна.
                .mask(verticalStack(spacing: 0) {
                    Color.clear.fixedFrame(height: m.body)
                    Color.black
                })
                // Строка REF (S15g) — над дорожками, не прокручивается.
                if m.refRow {
                    ArrRefHeader(model: model, rowH: m.rowH)
                        .fixedFrame(width: geo.size.width, height: m.rowH)
                        .offset(x: 0, y: ArrMetrics.top)
                }
            }
        }
    }
}

/// Строка заголовка: сверху регулятор громкости с метром, снизу имя слева (тап — выбор, двойной тап — меню дорожки) и
/// M, S справа в строку (решение пользователя).
struct ArrHeaderRow: View {
    let model: AppModel
    let index: Int
    let rowH: CGFloat
    @State private var lastTap: Date? = nil
    @State private var touching: Bool = false
    @State private var scrolled: Bool = false
    @State private var baseY: CGFloat = 0
    /// Высота строки имени; зазор под регулятором; содержимое строки с регулятором без отступов.
    static let nameH: CGFloat = 15
    static let space: CGFloat = 4
    static let volRow: CGFloat = ArrVolume.height + space + nameH

    var body: some View {
        if index < model.project.tracks.count {
            row(model.project.tracks[index])
        } else {
            Color.clear
        }
    }

    private func row(_ t: Track) -> some View {
        let selected: Bool = model.channel == .track && model.selectedTrack == index
        // Цвет дорожки (меню дорожки) — только у блоков; заголовок — как строка дорожек (решение пользователя).
        let bg: Color = theme.trackBg
        let fg: Color = theme.text
        // Отступ от краёв — один со всех сторон; сверху регулятор громкости с метром, снизу имя слева и M, S в строку
        // справа (решение пользователя). Низкая строка (COMPACT) — без регулятора, отступ меньше: всё — в высоте строки.
        let vol: Bool = rowH >= ArrHeaderRow.volRow + 8
        let need: CGFloat = vol ? ArrHeaderRow.volRow : ArrHeaderRow.nameH
        let pad: CGFloat = max(2, min(8, (rowH - need) / 2))
        let side: CGFloat = max(10, min(24, rowH - 2 * pad - (vol ? ArrVolume.height + ArrHeaderRow.space : 0)))
        return verticalStack(spacing: 0) {
            if vol { ArrVolume(model: model, channel: index) }
            Spacer(minLength: vol ? ArrHeaderRow.space : 0)
            horizontalStack(alignment: .bottom, spacing: 5) {
                Text(t.name)
                    .font(.system(size: 12, weight: selected ? .heavy : .semibold))
                    .lineLimit(1)
                    .foregroundStyle(fg)
                    .flexibleFrame(maxWidth: .infinity, alignment: .bottomLeading)
                horizontalStack(spacing: 4) {
                    ArrToggle(title: "M", on: t.mute, color: theme.rec, side: side) { model.toggleMute(index) }
                    ArrToggle(title: "S", on: t.solo, color: theme.accent, side: side) { model.toggleSolo(index) }
                }
            }
        }
        .padding(pad)
        // Заголовок — ровно на высоту строки дорожки (как блоки): между строками — зазор.
        .fixedFrame(height: rowH)
        .background(bg, in: UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 6, bottomTrailingRadius: 0,
                                                    topTrailingRadius: 0))
        // Выбранная — две жёлтые линии сверху и снизу (продолжаются по всей строке таймлайна).
        .overlay(alignment: .top) { Rectangle().fill(selected ? theme.accent : Color.clear).fixedFrame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(selected ? theme.accent : Color.clear).fixedFrame(height: 1) }
        .rectangularHitArea()
        .gesture(touch)
    }

    /// Палец вверх-вниз — прокрутка дорожек (EXPANDED; свайпов mute и solo нет — решение пользователя); без сдвига — тап.
    /// Сдвиг — в координатах экрана: строка сама едет при прокрутке, в своих координатах палец «дёргался».
    private var touch: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { g in
                if !touching {
                    touching = true
                    scrolled = false
                    baseY = model.arrPort.y
                }
                let dy: CGFloat = g.translation.height
                if !scrolled && abs(dy) >= 8 { scrolled = true }
                if scrolled && model.arrRowsScroll { model.arrPort.y = max(0, baseY - dy) }
            }
            .onEnded { _ in
                touching = false
                if !scrolled { tapped() }
            }
    }

    /// Тап — выбор дорожки; второй тап за 0,3 с — меню дорожки.
    private func tapped() {
        let now = Date()
        if let l = lastTap, now.timeIntervalSince(l) < 0.3 {
            lastTap = nil
            model.arrMenu = .track(track: index, anchor: .zero)
            return
        }
        lastTap = now
        model.select(track: index)
    }
}

/// Заголовок строки REF: сверху регулятор громкости REF; снизу REF, имя файла и темп файла (TempoDetect);
/// двойной тап — меню REF (LOAD, DELETE).
struct ArrRefHeader: View {
    let model: AppModel
    let rowH: CGFloat

    var body: some View {
        let name: String = model.project.arrange.ref?.name ?? ""
        // Как строка дорожки: сверху регулятор громкости REF с метром (в низкой строке — без него), снизу REF, имя
        // файла и темп в одну строку.
        let vol: Bool = rowH >= ArrHeaderRow.volRow + 8
        let pad: CGFloat = max(2, min(8, (rowH - (vol ? ArrHeaderRow.volRow : ArrHeaderRow.nameH)) / 2))
        return verticalStack(spacing: 0) {
            if vol { ArrVolume(model: model, channel: Levels.ref) }
            Spacer(minLength: vol ? ArrHeaderRow.space : 0)
            horizontalStack(spacing: 6) {
                Text("REF").font(.system(size: 12, weight: .heavy)).foregroundStyle(theme.text)
                Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.dim).lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                // Подгонка громкости на слух (в B измеритель — без неё).
                if model.refHeardTenths != 0 {
                    Text("MATCH " + String(format: "%+.1f dB", Double(model.refHeardTenths) / 10))
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(theme.dim)
                        .lineLimit(1).fixedSize()
                }
                Text(model.refBpmText).font(.system(size: 11, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(theme.text)
            }
        }
        .padding(pad)
        .fixedFrame(height: rowH)
        .background(theme.trackBg, in: UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 6,
                                                              bottomTrailingRadius: 0, topTrailingRadius: 0))
        .rectangularHitArea()
        .onTapGesture(count: 2) { model.arrMenu = .ref }
    }
}

/// Кнопка M или S: окантовка цветом, включённая — горит (как в MIX).
struct ArrToggle: View {
    let title: String
    let on: Bool
    let color: Color
    var side: CGFloat = 20
    let action: () -> Void

    var body: some View {
        Text(title)
            .font(.system(size: max(7, side / 2), weight: .bold))
            .foregroundStyle(on ? (title == "M" ? Color.white : theme.onAccent) : color)
            .fixedFrame(width: side + 2, height: side)
            .framed(on ? color : Color.clear, line: color, radius: 4)
            .rectangularHitArea()
            .onTapGesture { action() }
    }
}

/// Регулятор громкости в заголовке (вместо измерителя справа — решение пользователя, на пробу): метр в общем стиле
/// (MeterBars, по горизонтали: стерео — две полосы) и белый ползунок, как у измерителя справа. Дорожка — как регулятор
/// измерителя (SETTINGS → LEVEL: ABSOLUTE — громкость MIX, RELATIVE — подстройка), REF — громкость референса;
/// −∞…0 dB, справа — значение. Палец сначала вбок — громкость (вся ширина — вся шкала), сначала вверх-вниз —
/// прокрутка дорожек, без сдвига — тап (выбор дорожки).
struct ArrVolume: View {
    let model: AppModel
    let channel: Int
    @State private var touch: ArrVolumeTouch? = nil
    static let height: CGFloat = 22
    static let thumbW: CGFloat = 8
    static let label: CGFloat = 28

    var body: some View {
        let v: Double = model.meterVol(channel)
        let f: CGFloat = CGFloat(max(0, min(1, (v - Params.volMin) / -Params.volMin)))
        let track: Bool = channel < model.project.tracks.count
        let stereo: Bool = !track || model.trackStereo(channel)
        let muted: Bool = track && !model.project.audible(channel)
        return horizontalStack(spacing: 6) {
            GeometryReader { geo in
                let w: CGFloat = geo.size.width
                layerStack(alignment: .topLeading) {
                    // Значения кадра — параметрами вида (с временем кадра): иначе SwiftUI не перерисовывает Canvas.
                    FrameTimeline(fps: 60) { tl in
                        ArrMeter(bars: model.meters.bars(channel, stereo: stereo),
                                 duckDb: track ? model.meters.duckDb(channel) : 0, muted: muted, now: tl.date)
                    }
                    .allowsHitTesting(false)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(theme.text)
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(theme.bg, lineWidth: 1.5))
                        .fixedFrame(width: ArrVolume.thumbW, height: ArrVolume.height)
                        .shadow(color: Color.black.opacity(0.4), radius: 2, y: 1)
                        .position(x: f * w, y: ArrVolume.height / 2)
                        .allowsHitTesting(false)
                }
                .fixedFrame(width: w, height: ArrVolume.height)
                .rectangularHitArea()
                .gesture(drag(w))
            }
            Text(MeterColumn.fmtVol(v))
                .font(.system(size: 9)).monospacedDigit()
                .foregroundStyle(theme.dim)
                .fixedFrame(width: ArrVolume.label, alignment: .trailing)
        }
        .fixedFrame(height: ArrVolume.height)
    }

    /// Направление — по первому сдвигу больше 8 pt (как у прокрутки таймлайна): до него громкость не меняется.
    /// Координаты экрана: строка сама едет при прокрутке.
    private func drag(_ w: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { g in
                var t: ArrVolumeTouch = touch ?? ArrVolumeTouch(axis: nil, vol: model.meterVol(channel), y: model.arrPort.y)
                let dx: CGFloat = g.translation.width
                let dy: CGFloat = g.translation.height
                if t.axis == nil && hypot(dx, dy) >= ArrTouches.slop {
                    t.axis = abs(dx) > abs(dy) ? .horizontal : .vertical
                    if t.axis == .horizontal { model.beginGesture() }
                }
                touch = t
                if t.axis == .horizontal {
                    model.setMeterVol(channel, t.vol + Double(dx / max(1, w)) * -Params.volMin)
                } else if t.axis == .vertical && model.arrRowsScroll {
                    model.arrPort.y = max(0, t.y - dy)
                }
            }
            .onEnded { _ in
                guard let t = touch else { return }
                touch = nil
                if t.axis == .horizontal {
                    model.endGesture()
                } else if t.axis == nil && channel < model.project.tracks.count {
                    model.select(track: channel)
                }
            }
    }
}

/// Касание регулятора: направление (пока не выбрано — nil), громкость и прокрутка дорожек на начало.
struct ArrVolumeTouch {
    var axis: Axis?
    let vol: Double
    let y: CGFloat
}

/// Метр заголовка: полосы MeterBars по горизонтали (громкость растёт вправо), приглушение Sidechain — оранжевым справа
/// (24 dB — вся длина).
struct ArrMeter: View {
    let bars: [(level: Float, hold: Float)]
    let duckDb: Float
    let muted: Bool
    let now: Date

    var body: some View {
        Canvas { ctx, sz in
            let h: CGFloat = MeterBars.span(bars.count)
            let gr: CGFloat = duckDb <= -0.1 ? CGFloat(-duckDb / 24) : 0
            MeterBars.drawRow(ctx, CGRect(x: 0, y: (sz.height - h) / 2, width: sz.width, height: h), bars, theme: theme,
                              muted: muted, gr: gr)
        }
    }
}
