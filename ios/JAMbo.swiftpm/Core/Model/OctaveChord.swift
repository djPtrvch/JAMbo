/// Стрелки с экрана и MIDI входят в один жест; Capture подавляет обе октавы до полного отпускания.
package struct OctaveChord {
    private var held = [0, 0]
    private var captured = false

    package init() {}

    package mutating func press(_ arrow: Int) -> Bool {
        held[arrow] += 1
        guard !captured, held[1 - arrow] > 0 else { return false }
        captured = true
        return true
    }

    package mutating func release(_ arrow: Int, cancelled: Bool) -> Int? {
        guard held[arrow] > 0 else { return nil }
        held[arrow] -= 1
        let single = !cancelled && !captured && held[arrow] == 0
        if held[0] == 0 && held[1] == 0 { captured = false }
        return single ? (arrow == 0 ? 1 : -1) : nil
    }
}
