import XCTest
@testable import Core

final class TonalBalanceTests: XCTestCase {
    private func tone(_ hz: Double, gain: Float = 0.5, count: Int = TonalBalance.size) -> [Float] {
        (0..<count).map { gain * Float(sin(2 * .pi * hz * Double($0) / AudioCore.sampleRate)) }
    }

    private func analyze(_ left: [Float], _ right: [Float]) throws -> [Float] {
        let balance = TonalBalance()
        return try left.withUnsafeBufferPointer { l in
            try right.withUnsafeBufferPointer { r in
                try XCTUnwrap(balance.analyze(l.baseAddress!, r.baseAddress!, count: l.count, elapsed: 0.1))
            }
        }
    }

    func testBandEnergyAndLogFrequency() throws {
        for (band, hz) in [60.0, 500, 4_000, 12_000].enumerated() {
            let sine = tone(hz)
            let db = try analyze(sine, sine)
            XCTAssertEqual(db[band], 0, accuracy: 0.01)
            for b in 0..<4 where b != band { XCTAssertLessThan(db[b], -55) }
            let expected = Int((TonalBalance.position(at: hz) * Double(TonalBalance.fineCount - 1)).rounded())
            let peak = db.dropFirst(4).enumerated().max { $0.element < $1.element }
            XCTAssertLessThanOrEqual(abs(try XCTUnwrap(peak?.offset) - expected), 2)
        }
    }

    func testGainAndPolarityInvariance() throws {
        let bass = tone(80)
        let treble = tone(10_000)
        let original = try analyze(bass, treble)
        let quiet = try analyze(bass.map { $0 * 0.001 }, treble.map { $0 * 0.001 })
        XCTAssertEqual(original[0], -3.01, accuracy: 0.01)
        XCTAssertEqual(original[3], -3.01, accuracy: 0.01)
        for i in original.indices { XCTAssertEqual(original[i], quiet[i], accuracy: 0.02) }
        let mono = try analyze(bass, bass)
        let inverted = try analyze(bass, bass.map { -$0 })
        XCTAssertEqual(mono, inverted)
    }

    func testReferenceRangesAndProjectRoundTrip() throws {
        let count = Int(AudioCore.sampleRate) * 6
        let sample = SampleData(left: tone(80, count: count) + tone(10_000, count: count), right: nil)
        let profile = try XCTUnwrap(TonalBalance.reference(sample))
        XCTAssertTrue(profile.hasRanges)
        XCTAssertLessThanOrEqual(profile.lower[0], -10)
        XCTAssertGreaterThanOrEqual(profile.upper[0], 0)
        XCTAssertLessThanOrEqual(profile.lower[3], TonalBalance.floorDB)
        XCTAssertGreaterThan(profile.upper[3], -2)
        var project = Project()
        project.arrange.ref = ArrRef(key: "ref")
        project.arrange.ref?.tonalProfile = profile
        let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(restored.arrange.ref?.tonalProfile, profile)
        let legacy = try JSONDecoder().decode(ArrRef.self, from: Data(#"{"key":"legacy","name":"REF","offset":0,"gain":0}"#.utf8))
        XCTAssertNil(legacy.tonalProfile)
    }

    func testOldReferenceRequiresNewCorridor() throws {
        let sample = SampleData(left: tone(160), right: nil)
        let updated = try XCTUnwrap(TonalBalance.reference(sample))
        var project = Project()
        project.arrange.ref = ArrRef(key: "saved-ref")
        project.arrange.ref?.tonalProfile = TonalProfile(version: 2, lower: updated.lower, upper: updated.upper)
        let data = try JSONEncoder().encode(project)
        var restored = try JSONDecoder().decode(Project.self, from: data)
        let old = try XCTUnwrap(restored.arrange.ref?.tonalProfile)
        XCTAssertFalse(old.hasRanges)
        XCTAssertFalse(old.isCurrent)
        restored.arrange.ref?.tonalProfile = TonalBalance.reference(sample)
        XCTAssertEqual(restored.arrange.ref?.key, "saved-ref")
        XCTAssertTrue(restored.arrange.ref?.tonalProfile?.hasRanges == true)
        XCTAssertEqual(restored.arrange.ref?.tonalProfile, updated)
    }

    func testStableReferenceHasFourDBCorridorAndBassBoostExceedsIt() throws {
        let low = tone(100, gain: sqrt(0.37))
        let lowMid = tone(630, gain: sqrt(0.31))
        let highMid = tone(4_100, gain: sqrt(0.19))
        let high = tone(12_400, gain: sqrt(0.13))
        let rest = low.indices.map { lowMid[$0] + highMid[$0] + high[$0] }
        let flat = zip(low, rest).map { $0 + $1 }
        let boosted = zip(low, rest).map { $0 * 2.82 + $1 }
        let before = try analyze(flat, flat)
        let after = try analyze(boosted, boosted)
        let profile = try XCTUnwrap(TonalBalance.reference(SampleData(left: flat, right: nil)))
        for i in before.indices {
            let lower = profile.lower[i]
            let upper = profile.upper[i]
            XCTAssertEqual(upper - lower, 4, accuracy: 0.001)
            XCTAssertEqual((lower + upper) / 2, before[i], accuracy: 0.051)
        }
        XCTAssertEqual((profile.lower[0] + profile.upper[0]) / 2, -4.3, accuracy: 0.01)
        XCTAssertGreaterThan(after[0], profile.upper[0])
    }

    func testABTapRejectsThroughMasterAndTransition() {
        let scope = MasterScope()
        scope.mask.store(MasterScope.gonioBit)
        let ref = RefPlayer()
        let levels = Levels()
        let n = 1024
        var l = [Float](repeating: 0.2, count: n)
        var r = l

        func block(_ b: Bool) {
            let feeds = ref.mixPre(refB: b, &l, &r, n: n, levels: levels)
            scope.gonio(l, r, n, refFeedsMaster: feeds)
        }

        for _ in 0..<20 { block(true) }
        XCTAssertGreaterThan(scope.tonalEnd, 0, "B мимо мастера")
        ref.throughMaster.store(1)
        block(true)
        XCTAssertEqual(scope.tonalEnd, 0, "B через мастер")
        block(false)
        XCTAssertEqual(scope.tonalEnd, 0, "Переход B → A")
        for _ in 0..<100 { block(false) }
        XCTAssertEqual(scope.tonalEnd, 0, "Окно ещё содержит переход")
        for _ in 0..<20 { block(false) }
        XCTAssertGreaterThan(scope.tonalEnd, 0, "Снова чистое окно A")
    }
}
