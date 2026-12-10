import SwiftUI

/// Общий тип GeometryReader для крупных окон. Размер и содержимое по-прежнему вычисляет SwiftUI.
func measuredView<Content: View>(@ViewBuilder _ content: @escaping (GeometryProxy) -> Content) -> GeometryReader<AnyView> {
    GeometryReader { AnyView(content($0)) }
}

// Наружу передаём один тип вместо полной вложенной раскладки. Внутри остаётся обычный
// стек SwiftUI: его дочерние элементы, выравнивание и интервалы сохраняются.
@MainActor
func horizontalStack<Content: View>(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil,
                                    @ViewBuilder content: () -> Content) -> AnyView {
    AnyView(HStack(alignment: alignment, spacing: spacing, content: content))
}

@MainActor
func verticalStack<Content: View>(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil,
                                  @ViewBuilder content: () -> Content) -> AnyView {
    AnyView(VStack(alignment: alignment, spacing: spacing, content: content))
}

@MainActor
func layerStack<Content: View>(alignment: Alignment = .center, @ViewBuilder content: () -> Content) -> AnyView {
    AnyView(ZStack(alignment: alignment, content: content))
}

// Один тип содержимого у повторяющихся модификаторов сокращает число вариантов
// раскладки, которые компилирует Playgrounds. Размеры и область касания задаёт SwiftUI.
extension View {
    func fixedFrame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> AnyView {
        AnyView(AnyView(self).frame(width: width, height: height, alignment: alignment))
    }

    func flexibleFrame(minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil,
                       minHeight: CGFloat? = nil, idealHeight: CGFloat? = nil, maxHeight: CGFloat? = nil,
                       alignment: Alignment = .center) -> AnyView {
        AnyView(AnyView(self).frame(minWidth: minWidth, idealWidth: idealWidth, maxWidth: maxWidth,
                                    minHeight: minHeight, idealHeight: idealHeight, maxHeight: maxHeight,
                                    alignment: alignment))
    }

    func rectangularHitArea() -> AnyView {
        AnyView(AnyView(self).contentShape(Rectangle()))
    }
}

/// Кнопка приложения: скруглённый прямоугольник панели, жирная подпись; горит акцентом, когда active.
struct InkButton: View {
    let title: String
    var active: Bool = false
    var height: CGFloat = 48
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).lineLimit(1).minimumScaleFactor(0.7)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(active ? theme.onAccent : theme.text)
                .flexibleFrame(maxWidth: .infinity, minHeight: height)
                .background(active ? theme.accent : theme.panel, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}

/// Бутерброд — только полоски, без фона.
struct BurgerButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { _ in
                    Capsule().fill(theme.text).fixedFrame(width: 22, height: 2)
                }
            }
            .fixedFrame(width: 48, height: 48)
            .rectangularHitArea()
        }
        .buttonStyle(.plain)
    }
}

/// Заголовок раздела меню (menu-head: 12 px, жирный, разрядка).
struct MenuHead: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(theme.text)
            .flexibleFrame(maxWidth: .infinity, alignment: .leading)
    }
}
