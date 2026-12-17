/// Отметки запуска в консоли Playgrounds (Show Console) — где остановился запуск; только в отладочной сборке.
public func trace(_ text: @autoclosure () -> String) {
    #if DEBUG
    print("JAMbo: \(text())")
    #endif
}
