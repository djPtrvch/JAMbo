/// Удержание с SHIFT: при неподвижном удержании от 1 с сохраняет значение по умолчанию один раз во время удержания;
/// короткое отпускание даёт тап. Поворот и отмена поглощают касание целиком.
public struct KnobShiftGesture {
    public enum Action: Equatable {
        case tap
        case saveDefault
    }

    public let beganAt: Double
    private var cancelled = false
    private var saved = false

    public var isCancelled: Bool { cancelled }

    public init(beganAt: Double) {
        self.beganAt = beganAt
    }

    public mutating func moved(x: Double, y: Double, tolerance: Double) {
        if !saved && x * x + y * y >= tolerance * tolerance { cancel() }
    }

    public mutating func cancel() {
        if !saved { cancelled = true }
    }

    public mutating func hold(at time: Double, canSaveDefault: Bool) -> Action? {
        guard !cancelled, !saved, canSaveDefault, time - beganAt >= 1 else { return nil }
        saved = true
        return .saveDefault
    }

    public func release(at time: Double, canSaveDefault: Bool) -> Action? {
        guard !cancelled, !saved else { return nil }
        return canSaveDefault && time - beganAt >= 1 ? .saveDefault : .tap
    }
}
