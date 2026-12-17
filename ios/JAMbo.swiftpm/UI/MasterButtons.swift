import Core
import SwiftUI

// Кнопки мастера: при MST на месте LFO1–3 и ENV (сетка 2×2: COMP, CLIP / SAT, LIM). Тап — окно модуля (S6);
// с зажатой SHIFT — BYPASS модуля (кнопка с SHIFT не меняется, 16.11). Рамка цветом модуля — модуль работает (bypass
// выключен); bypass включён — рамки нет.

extension AppModel {
    func pressMasterModule(_ module: Int) {
        if shiftHeld { toggleMasterBypass(module) } else { openMasterWindow(module) }
    }

    /// Bypass модуля мастера (номер — как MasterScope: SAT 0, COMP 1, CLIP 2, LIM 3).
    func masterBypass(_ m: Int) -> Bool {
        switch m {
        case MasterScope.sat: return project.satBypass
        case MasterScope.comp: return project.cmpBypass
        case MasterScope.clip: return project.clipBypass
        default: return project.limBypass
        }
    }

    /// Включить и выключить bypass модуля (одна запись в UNDO).
    func toggleMasterBypass(_ m: Int) {
        edit { p in
            switch m {
            case MasterScope.sat: p.satBypass.toggle()
            case MasterScope.comp: p.cmpBypass.toggle()
            case MasterScope.clip: p.clipBypass.toggle()
            default: p.limBypass.toggle()
            }
        }
    }
}

struct MasterButton: View {
    let model: AppModel
    let module: Int

    var body: some View {
        let names: [String] = ["SAT", "COMP", "CLIP", "LIM"]
        let colors: [Color] = [theme.text, theme.accent, theme.gr, theme.rec]
        let bypass: Bool = model.masterBypass(module)
        return Text(names[module])
            .font(.system(size: 13, weight: .semibold))
            .tracking(1)
            .foregroundStyle(theme.text)
            .tile(theme.panel2)
            .overlay(RoundedRectangle(cornerRadius: Layout.radius).stroke(bypass ? Color.clear : colors[module], lineWidth: 1))
            .rectangularHitArea()
            .onTapGesture { model.pressMasterModule(module) }
            .midiTarget(model, MidiButtons.masterModules[module])
    }
}
