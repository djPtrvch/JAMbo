import Core
import SwiftUI

/// Раздел ARP в меню под CHORD (не на ударной дорожке): GATE; OCTAVES, RATE и LATCH — в окне CHORD в режиме ARP.
/// Настройки дорожки — в проекте, без записи UNDO (как ход игры).
enum ArpMenuSection {
    @ViewBuilder
    static func view(_ model: AppModel) -> some View {
        verticalStack(alignment: .leading, spacing: 6) {
            MenuHead(title: "ARP")
            ArpGateSlider(model: model)
        }
    }
}

/// GATE арпеджио: ползунок 10–100 %, палец вбок; двойной тап — 50 %.
struct ArpGateSlider: View {
    let model: AppModel

    var body: some View {
        let g: Double = model.track.arp.gate
        let pct: Int = Int((g * 100).rounded())
        let n: Double = (g - Arp.gateMin) / (1 - Arp.gateMin)
        return verticalStack(alignment: .leading, spacing: 6) {
            horizontalStack {
                Text("GATE").font(.system(size: 13, weight: .bold)).foregroundStyle(theme.text)
                Spacer()
                Text("\(pct)%").font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(theme.text)
            }
            GeometryReader { geo in
                menuSliderBar(geo.size.width, n)
                    .rectangularHitArea()
                    .gesture(drag(geo.size.width))
                    // Двойной тап — значение по умолчанию (50 %).
                    .simultaneousGesture(TapGesture(count: 2).onEnded { model.setArpGate(TrackArp().gate) })
            }
            .fixedFrame(height: 24)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
    }

    private func drag(_ w: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                let n: Double = Double(min(max(0, v.location.x / max(1, w)), 1))
                let g: Double = Arp.gateMin + n * (1 - Arp.gateMin)
                model.setArpGate((g * 100).rounded() / 100)
            }
    }
}
