/// Действие SHIFT определяется один раз, при отпускании. Поворот и отмена
/// поглощают касание целиком, даже если ручка вернулась в исходную точку.
public struct KnobShiftGesture {
    public enum Action: Equatable {
        case tap
        case saveDefault
    }

    private let beganAt: Double
    private var cancelled = false

    public init(beganAt: Double) {
        self.beganAt = beganAt
    }

    public mutating func moved(x: Double, y: Double, tolerance: Double) {
        if x * x + y * y >= tolerance * tolerance { cancel() }
    }

    public mutating func cancel() {
        cancelled = true
    }

    public func release(at time: Double, canSaveDefault: Bool) -> Action? {
        guard !cancelled else { return nil }
        return canSaveDefault && time - beganAt >= 1 ? .saveDefault : .tap
    }
}
