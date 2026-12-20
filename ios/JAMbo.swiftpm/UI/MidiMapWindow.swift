import Core
import JAMboAudio
import SwiftUI

/// Окно MIDI MAP (S13c): плавающее, не закрывает экран, перетаскивается за
/// заголовок (положение — до перезапуска). В заголовке слева Unmap (на страницах выбора — «‹»), по центру цель,
/// справа ✕. Строка с «›» открывает выбор на месте списка. Движение контроллера, пока окно открыто, задаёт Number,
/// Channel, Event type и Input port.
struct MidiMapWindow: View {
    let model: AppModel
    let screen: CGSize
    @State private var dragFrom: CGPoint? = nil

    static let width: CGFloat = 340

    var body: some View {
        let p: CGPoint = position
        return verticalStack(spacing: 0) {
            header
            Divider().overlay(theme.line)
            MenuScroll { MidiMapBody.view(model).padding(12) }
        }
        .fixedFrame(width: MidiMapWindow.width, height: max(160, min(520, screen.height - p.y - 16)))
        .framed(theme.panel, line: theme.line)
        .shadow(color: Color.black.opacity(0.35), radius: 12, y: 4)
        .offset(x: p.x, y: p.y)
    }

    /// Левый верхний угол: перетащенный или по центру над полосой LEARN; в пределах экрана.
    private var position: CGPoint {
        let w: CGFloat = MidiMapWindow.width
        let p: CGPoint = model.midiLearn.mapPos ?? CGPoint(x: (screen.width - w) / 2, y: max(8, screen.height / 2 - 260))
        let x: CGFloat = min(screen.width - w - 8, max(8, p.x))
        let y: CGFloat = min(screen.height - 52, max(8, p.y))
        return CGPoint(x: x, y: y)
    }

    private var header: some View {
        let page: MidiMapPage = model.midiLearn.mapPage
        let title: String = page == .main ? (model.midiLearn.mapTarget?.label ?? "") : page.title
        return horizontalStack(spacing: 6) {
            if page == .main {
                MenuItem(title: "Unmap", enabled: model.mapMapped, red: model.mapMapped) { model.mapUnmap() }.fixedFrame(width: 76)
            } else {
                MenuItem(title: "‹") { model.midiLearn.mapPage = .main }.fixedFrame(width: 44)
            }
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(theme.text)
                .lineLimit(1)
                .flexibleFrame(maxWidth: .infinity)
            MenuItem(title: "✕") { model.closeMap() }.fixedFrame(width: 44)
        }
        .padding(6)
        .fixedFrame(height: 50)
        .rectangularHitArea()
        .gesture(dragHeader)
    }

    private var dragHeader: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { g in
                if dragFrom == nil { dragFrom = position }
                let o: CGPoint = dragFrom ?? .zero
                model.midiLearn.mapPos = CGPoint(x: o.x + g.translation.width, y: o.y + g.translation.height)
            }
            .onEnded { _ in dragFrom = nil }
    }
}

/// Содержимое окна: главная страница или выбор.
enum MidiMapBody {
    @ViewBuilder
    static func view(_ model: AppModel) -> some View {
        if let m = model.mapCurrent {
            switch model.midiLearn.mapPage {
            case .main: MidiMapMain(model: model, m: m)
            case .range: MidiRangeEditor(model: model, m: m)
            default: MidiMapOptions(model: model, m: m)
            }
        }
    }
}

/// Строка окна: подпись, значение и «›» (тап — страница выбора).
struct MidiMapLine: View {
    let label: String
    let value: String
    var go: (() -> Void)? = nil

    var body: some View {
        horizontalStack(spacing: 8) {
            Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
            Spacer(minLength: 8)
            Text(value).font(.system(size: 13)).foregroundStyle(theme.dim).lineLimit(1)
            if go != nil { Text("›").font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.dim) }
        }
        .fixedFrame(height: 40)
        .rectangularHitArea()
        .onTapGesture { go?() }
    }
}

/// Главная страница: Device (устройство маппинга), пояснение; Number, Channel, Event type, Control type, Encoder, Range, Action, Condition;
/// ниже — порты: Input port и Feedback port.
struct MidiMapMain: View {
    let model: AppModel
    let m: MidiMapping

    var body: some View {
        // Строки — списком (S14, объём сборки): у компилятора один тип вместо цепочки видов. Number — всегда третья
        // строка (её состояние ввода не сбивается: условные строки — ниже).
        let rows: [AnyView] = mainRows
        return verticalStack(alignment: .leading, spacing: 0) {
            ForEach(rows.indices, id: \.self) { i in rows[i] }
        }
    }

    private var mainRows: [AnyView] {
        var r: [AnyView] = [
            AnyView(MidiMapLine(label: "Device", value: m.dev)),
            AnyView(SettingsNote(text: model.mapMapped ? "Move a control to remap."
                : "Not mapped yet — move a control on your MIDI device or set the fields.").padding(.vertical, 6)),
            AnyView(MidiNumberLine(model: model, m: m)),
            line("Channel", "\(m.src.ch + 1)", .channel),
            line("Event type", m.src.type == .cc ? "CC" : "Note", .event),
            line("Control type", model.midiButtonControl(m).title, .control)
        ]
        if continuous && m.control == .rel { r.append(line("Encoder", MidiMapOptions.encName(m.enc), .encoder)) }
        if showsRange { r.append(line("Range", "\(pct(m.min)) – \(pct(m.max)) %", .range)) }
        if case .press = m.target { r.append(actionLine) }
        r.append(line("Condition", MidiMapOptions.condName(m), .cond))
        r.append(AnyView(Divider().overlay(theme.line).padding(.vertical, 6)))
        let defaultPort = m.usesAllInputs ? "All Devices" : "Device"
        r.append(line("Input port", model.midiPortName(m.input, inputs: true, none: defaultPort), .port))
        r.append(line("Feedback port", feedbackName, .feedback))
        if allPages { r.append(AnyView(applyAll)) }
        if let target = m.target.eq, target.scope == nil, m.cond != .clip, model.mapMapped {
            r.append(AnyView(applyAllEq))
        }
        if let group = model.mapNumberedGroup {
            let first = m.src.num - group.index + 1
            r.append(AnyView(applyButton(group.prefix == "STEP " ? "Apply to all steps" : "Apply to all tracks") {
                model.mapApplyNumbered()
            }.disabled(first < 0 || first + group.count > 128)))
        }
        return r
    }

    private var applyAllEq: some View {
        verticalStack(alignment: .leading, spacing: 0) {
            Divider().overlay(theme.line).padding(.vertical, 6)
            applyButton("Apply to all EQ") { model.mapApplyAllEq() }
            SettingsNote(text: "Copies this device’s EQ assignments to TRACK, FX, MOD, MIX and MST.")
        }
    }

    /// APPLY TO ALL PAGES — у назначенной ручки в условии Current page.
    private var allPages: Bool {
        guard case .knob = m.target else { return false }
        return m.cond != .clip && model.mapMapped
    }

    private var applyAll: some View {
        verticalStack(alignment: .leading, spacing: 0) {
            Divider().overlay(theme.line).padding(.vertical, 6)
            applyButton("Apply to all pages") { model.mapApplyAllPages() }
            SettingsNote(text: "All 16 knobs mapped on this page get the same controls on TRACK, FX, MOD, MIX and MST; on each page they set that page's parameters.")
        }
    }

    private func applyButton(_ title: String, action: @escaping () -> Void) -> some View {
        InkButton(title: title, height: 40, action: action)
    }

    private var continuous: Bool { return model.midiContinuous(m.target) }

    /// Action нажатия ручки; при KNOB PRESS: TOUCH (MIDI → GENERAL) — как палец, без выбора.
    private var actionLine: AnyView {
        if model.settings.midi.pressTouch {
            return AnyView(MidiMapLine(label: "Action", value: "Touch (tap, double tap)"))
        } else {
            return AnyView(line("Action", MidiMapOptions.actionName(m.press), .action))
        }
    }

    /// Range — у ручек и регуляторов, у нажатия ручки — с действием PARAM.
    private var showsRange: Bool {
        if case .press = m.target { return m.press == .param && !model.settings.midi.pressTouch }
        return continuous
    }

    private var feedbackName: String {
        switch m.port {
        case .standard: return "Device"
        case .none: return "None"
        case .device(let id): return model.midiPortName(id, inputs: false, none: "None")
        case .devices(let ids): return "\(ids.count) outputs"
        case .controller(let n): return "All " + n
        }
    }

    private func pct(_ n: Double) -> Int { return Int((n * 100).rounded()) }

    private func line(_ label: String, _ value: String, _ go: MidiMapPage) -> AnyView {
        return AnyView(MidiMapLine(label: label, value: value) { model.midiLearn.mapPage = go })
    }
}

/// Number: ввод числом 0–127 (× очищает); занятый другой целью номер — жёлтое «used by …» (при записи маппинг
/// переходит сюда).
struct MidiNumberLine: View {
    let model: AppModel
    let m: MidiMapping
    @State private var text: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        horizontalStack(spacing: 8) {
            Text("Number").font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
            Spacer(minLength: 8)
            if let w = warning { Text("used by " + w).font(.system(size: 11)).foregroundStyle(theme.accent).lineLimit(1) }
            TextField("", text: $text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 13).monospacedDigit())
                .fixedFrame(width: 48)
                .focused($focused)
                .tint(theme.text)
                .onSubmit { commit() }
            Text("×").font(.system(size: 16)).foregroundStyle(theme.dim)
                .onTapGesture {
                    text = ""
                    focused = true
                }
        }
        .fixedFrame(height: 40)
        .onAppear { text = "\(m.src.num)" }
        .onChange(of: m.src.num) { _, n in if !focused { text = "\(n)" } }
        .onChange(of: focused) { _, f in if !f { commit() } }
        .onChange(of: text) { _, t in
            let digits: String = String(t.filter { $0.isNumber }.prefix(3))
            if digits != t { text = digits }
        }
    }

    private var warning: String? {
        guard let n = Int(text), n <= 127 else { return nil }
        return model.mapClash(n)
    }

    private func commit() {
        guard let n = Int(text), n <= 127 else {
            text = "\(m.src.num)"
            return
        }
        if n != m.src.num { model.mapUpdate { $0.src.num = n } }
    }
}
