/// Условие A:B: триг срабатывает на проходе A из каждых B проходов паттерна.
package enum TrigCondition {
    package static let id = "trigCondition"
    /// Ноль — OFF. Старшая тетрада — период, младшая — номер прохода с нуля.
    private static let codes: [UInt8] = {
        var result: [UInt8] = [0]
        for period in 2...8 {
            for pass in 0..<period { result.append(UInt8(period * 16 + pass)) }
        }
        return result
    }()

    static let labels: [String] = codes.map { code in
        if code == 0 { return "OFF" }
        return "\(Int(code & 15) + 1):\(code >> 4)"
    }

    static func code(_ setting: Double) -> UInt8 {
        let value = setting.rounded()
        guard value >= 0 && value < Double(codes.count) else { return 0 }
        return codes[Int(value)]
    }

    @inline(__always)
    static func allows(_ code: UInt8, elapsed: Int, patternTicks: Int) -> Bool {
        if code == 0 { return true }
        let pass = max(0, elapsed) / patternTicks
        return pass % Int(code >> 4) == Int(code & 15)
    }
}

extension Track {
    /// Режим отображения ручки хранится вместе с дорожкой, независимо от значения условия.
    package var showsTrigCondition: Bool {
        get { return params["trigConditionMode"] == 1 }
        set { params["trigConditionMode"] = newValue ? 1 : nil }
    }
}
