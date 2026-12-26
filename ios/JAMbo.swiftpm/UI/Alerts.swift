import Core
import SwiftUI

/// Системные окна ввода и сообщения — общими функциями с AnyView (18.11, объём сборки в Playgrounds): .alert на месте
/// даёт каждому окну свой обобщённый тип и его функции, здесь тип один на все окна.
extension View {
    /// Поле ввода: OK — ok, Cancel — закрыть; extra — ещё одна кнопка перед Cancel (FILE BPM — AUTO).
    func inputAlert(_ title: String, shown: Binding<Bool>, text: Binding<String>, keyboard: UIKeyboardType = .default,
                    extra: String? = nil, extraAction: @escaping () -> Void = {}, ok: @escaping () -> Void) -> AnyView {
        AnyView(InputAlertView(content: AnyView(self), title: title, shown: shown, text: text,
                               keyboard: keyboard, extra: extra, extraAction: extraAction, ok: ok))
    }

    /// Сообщение с кнопкой OK (cancel — роль .cancel, как было на месте); message — текст под заголовком.
    func noticeAlert(_ title: String, shown: Binding<Bool>, message: String? = nil, cancel: Bool = true,
                     ok: @escaping () -> Void = {}) -> AnyView {
        let base: AnyView = AnyView(self)
        let role: ButtonRole? = cancel ? .cancel : nil
        return AnyView(base.alert(title, isPresented: shown) {
            Button("OK", role: role, action: ok)
        } message: {
            if let m = message { Text(m) }
        })
    }
}

private struct InputAlertView: View {
    let content: AnyView
    let title: String
    @Binding var shown: Bool
    @Binding var text: String
    let keyboard: UIKeyboardType
    let extra: String?
    let extraAction: () -> Void
    let ok: () -> Void
    @AppStorage("dialogKeyboard") private var embedded = true

    var body: some View {
        if embedded {
            content.sheet(isPresented: $shown) {
                VStack(spacing: 10) {
                    Text(title).font(.headline)
                    DialogKeyboard(text: $text, numeric: keyboard == .decimalPad || keyboard == .numbersAndPunctuation ||
                                   keyboard == .numberPad || keyboard == .asciiCapableNumberPad)
                    HStack {
                        Button("Cancel") { shown = false }
                        Spacer()
                        if let extra { Button(extra) { extraAction(); shown = false } }
                        Button("OK") { ok(); shown = false }
                            .keyboardShortcut(.defaultAction)
                    }
                    .padding(.horizontal, 8)
                }
                .padding(16)
                .foregroundStyle(.white)
                .preferredColorScheme(.dark)
                .presentationDetents([.height(270)])
                .presentationBackground(Color(white: 0.10))
            }
        } else {
            content.alert(title, isPresented: $shown) {
                TextField(title, text: $text).keyboardType(keyboard)
                Button("OK", action: ok)
                if let extra { Button(extra, action: extraAction) }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}

struct DialogKeyboard: View {
    @Binding var text: String
    var numeric = false
    @State private var uppercase = false
    @State private var symbols = false
    @State private var replaceOnNextKey = true

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(text.isEmpty ? " " : text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .monospacedDigit()
                Spacer(minLength: 0)
                Button { text = ""; replaceOnNextKey = false } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .accessibilityLabel("Clear")
                .disabled(text.isEmpty)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(Color(white: 0.18), in: RoundedRectangle(cornerRadius: 6))
            .onTapGesture { replaceOnNextKey = false }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 3) {
                    ForEach(row, id: \.self) { key in
                        Button { press(key) } label: {
                            Text(key == "Space" ? "space" : key)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 31)
                                .background(Color(white: 0.22), in: RoundedRectangle(cornerRadius: 5))
                        }
                        .accessibilityLabel(key == "⌫" ? "Delete" : key)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    private var rows: [[String]] {
        if numeric { return [Array("12345").map(String.init), Array("67890").map(String.init), ["-", ".", "k", "⌫"]] }
        if symbols { return [Array("1234567890").map(String.init), Array("-_.,+()@#").map(String.init), ["ABC", "Space", "⌫"]] }
        let letters = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        return letters.map { Array(uppercase ? $0.uppercased() : $0).map(String.init) }
            + [[uppercase ? "⇧" : "↑", "123", "Space", "⌫"]]
    }

    private func press(_ key: String) {
        switch key {
        case "⇧", "↑": uppercase.toggle()
        case "123", "ABC": symbols.toggle()
        case "⌫":
            if !text.isEmpty { text.removeLast() }
            replaceOnNextKey = false
        default:
            if replaceOnNextKey { text = ""; replaceOnNextKey = false }
            text.append(key == "Space" ? " " : key)
        }
    }
}
