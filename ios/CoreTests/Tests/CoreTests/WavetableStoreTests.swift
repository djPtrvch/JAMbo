import XCTest
@testable import Core

/// Кэш таблиц WTABLE: все ожидающие получают готовность, предзагрузка, очистка своих таблиц.
final class WavetableStoreTests: XCTestCase {
    #if DEBUG
    func testSharedLimitAndPromotion() {
        let store = WavetableStore()
        let trace = WavetableTrace()
        store.generationTrace = { event, _ in trace.append(event) }

        let first = WavetableKey.builtin("PWM")
        let promoted = WavetableKey.builtin("ORGAN")
        let preview = WavetableKey.builtin("METAL")
        let firstReady = expectation(description: "running preload")
        let warmReady = expectation(description: "original waiter")
        let urgentReady = expectation(description: "promoted waiter")
        let previewReady = expectation(description: "preview")
        XCTAssertNil(store.table(first, source: .projectPreload) { firstReady.fulfill() })
        XCTAssertNil(store.table(promoted, source: .projectPreload) { warmReady.fulfill() })
        XCTAssertNil(store.display(preview, source: .libraryPreload) { previewReady.fulfill() })
        XCTAssertNil(store.table(promoted, source: .selection) { urgentReady.fulfill() })
        wait(for: [firstReady, warmReady, urgentReady, previewReady], timeout: 30)

        let events = trace.snapshot()
        XCTAssertEqual(events.filter { $0.hasPrefix("wavetable.table.promoted key=\(promoted) ") }.count, 1)
        let starts = events.filter { $0.contains(".begin ") }
        XCTAssertEqual(starts.count, 3)
        XCTAssertTrue(starts.contains { $0.contains("key=\(promoted) source=selection in_flight=2 preload_in_flight=1") })
        XCTAssertTrue(starts.contains { $0.hasPrefix("wavetable.preview.begin key=\(preview) ") })
        XCTAssertTrue(starts.allSatisfy {
            $0.contains(" in_flight=1 ") || $0.contains(" in_flight=2 ")
        })
        XCTAssertTrue(starts.allSatisfy {
            $0.contains(" preload_in_flight=0 ") || $0.contains(" preload_in_flight=1 ")
        })
        XCTAssertNotNil(store.ready[promoted])
        XCTAssertNotNil(store.displays[preview])
    }
    #endif

    func testWaitersAndPrune() {
        let s = WavetableStore()
        let key = WavetableKey.builtin("PWM")
        let a = expectation(description: "first")
        let b = expectation(description: "second")
        XCTAssertNil(s.table(key, done: { a.fulfill() }))
        XCTAssertNil(s.table(key, done: { b.fulfill() }), "строится — второй ждёт тоже")
        wait(for: [a, b], timeout: 30)
        XCTAssertNotNil(s.table(key, done: {}))
        s.prune(keep: [])
        XCTAssertNotNil(s.ready[key], "встроенные остаются")
    }

    func testPreloadBuiltins() {
        let s = WavetableStore()
        s.preloadBuiltins()
        let done = expectation(description: "all")
        func check() {
            if WavetableKey.builtins.allSatisfy({ s.ready[WavetableKey.builtin($0)] != nil }) {
                done.fulfill()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { check() }
            }
        }
        check()
        wait(for: [done], timeout: 60)
    }
}

#if DEBUG
private final class WavetableTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [String] = []

    func append(_ event: String) {
        lock.lock()
        defer { lock.unlock() }
        events.append(event)
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
}
#endif

/// Таблица показа своей таблицы — из WAV, без звуковой: пила 2 кадра → кадры пилы к пику 1, без постоянной.
final class WavetableUserDisplayTests: XCTestCase {
    func testUserDisplayFromSamples() {
        let fs = 256
        var s: [Float] = []
        for f in 0..<2 { for j in 0..<fs { s.append(Float(j) / Float(fs) * (f == 0 ? 1 : 0.5) + 0.3) } }
        let d = WtDisplay.user(s, frameSize: fs)
        XCTAssertEqual(d.data.count, WtDisplay.frames * WtDisplay.size)
        let peak: Float = d.data.map { abs($0) }.max() ?? 0
        XCTAssertEqual(peak, 1, accuracy: 1e-4)
        let row0 = d.data[0..<WtDisplay.size]
        XCTAssertEqual(row0.reduce(0, +) / Float(WtDisplay.size), 0, accuracy: 1e-4, "без постоянной")
        XCTAssertLessThan(row0.first!, row0[row0.startIndex + 200], "пила растёт")
    }
}
