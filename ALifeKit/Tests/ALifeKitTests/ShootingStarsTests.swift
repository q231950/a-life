import XCTest
@testable import ALifeClient

/// The shooting stars: now and then while the stars are out, never by day,
/// each a short streak slanting down the sky.
final class ShootingStarsTests: XCTestCase {
    /// The same random choices every time.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private let start = Date(timeIntervalSinceReferenceDate: 818_000_000)
    private let degree = Double.pi / 180

    /// Runs the shooting stars for `seconds`, a frame at a time, with the
    /// stars as clear as `starlight` says at each moment, and returns each
    /// one that flew, once.
    private func watch(
        for seconds: TimeInterval,
        seed: UInt64 = 1,
        starlight: (TimeInterval) -> Double = { _ in 1 }
    ) -> [ShootingStar] {
        var generator = SeededGenerator(state: seed)
        var stars = ShootingStars()
        var seen: [ShootingStar] = []
        for frame in 0...Int(seconds * 10) {
            let elapsed = Double(frame) / 10
            if let star = stars.update(at: start.addingTimeInterval(elapsed), starlight: starlight(elapsed), using: &generator),
               seen.last != star {
                seen.append(star)
            }
        }
        return seen
    }

    func testNoneFlyByDay() {
        XCTAssertTrue(watch(for: 3600, starlight: { _ in 0 }).isEmpty)
        // Nor while the stars are only just coming out.
        XCTAssertTrue(watch(for: 3600, starlight: { _ in ShootingStars.leastStarlight - 0.01 }).isEmpty)
    }

    func testTheyFlyNowAndThenAtNight() {
        let seen = watch(for: 3600)
        // One every 10 to 40 seconds.
        XCTAssertGreaterThanOrEqual(seen.count, 3600 / 40 - 1)
        XCTAssertLessThanOrEqual(seen.count, 3600 / 10)
        XCTAssertGreaterThanOrEqual(seen[0].start.timeIntervalSince(start), ShootingStars.gaps.lowerBound - 0.1)
        for (earlier, later) in zip(seen, seen.dropFirst()) {
            let gap = later.start.timeIntervalSince(earlier.start)
            XCTAssertGreaterThanOrEqual(gap, ShootingStars.gaps.lowerBound - 0.1)
            // Up to a frame late.
            XCTAssertLessThanOrEqual(gap, ShootingStars.gaps.upperBound + 0.11)
        }
    }

    func testTheyStopWhenTheStarsFadeAndStartAgainAtNightfall() {
        // Night for ten minutes, day for ten, then night again.
        let seen = watch(for: 1800) { elapsed in elapsed < 600 || elapsed >= 1200 ? 1 : 0 }
        let byDay = seen.filter {
            let at = $0.start.timeIntervalSince(start)
            return at >= 600 && at < 1200
        }
        XCTAssertTrue(byDay.isEmpty)
        XCTAssertTrue(seen.contains { $0.start.timeIntervalSince(start) < 600 })
        // The first after nightfall waits a gap.
        let after = seen.first { $0.start.timeIntervalSince(start) >= 1200 }
        XCTAssertNotNil(after)
        if let after {
            XCTAssertGreaterThanOrEqual(after.start.timeIntervalSince(start), 1200 + ShootingStars.gaps.lowerBound - 0.1)
        }
    }

    func testTheSameChoicesMakeTheSameShootingStars() {
        XCTAssertEqual(watch(for: 600, seed: 7), watch(for: 600, seed: 7))
        XCTAssertNotEqual(watch(for: 600, seed: 7), watch(for: 600, seed: 8))
    }

    func testEachIsAShortStreakSlantingDownTheSky() {
        var generator = SeededGenerator(state: 3)
        for _ in 0..<500 {
            let star = ShootingStar.random(at: start, using: &generator)
            XCTAssertTrue(ShootingStar.durations.contains(star.duration))
            XCTAssertTrue(ShootingStar.elevations.contains(star.elevation))
            XCTAssertTrue(ShootingStar.lengths.contains(star.length))
            XCTAssertLessThanOrEqual(abs(star.slant), ShootingStar.greatestSlant)

            let first = star.direction(at: 0), last = star.direction(at: 1)
            XCTAssertEqual(first.elevation, star.elevation, accuracy: 1e-9)
            XCTAssertEqual(first.azimuth, star.azimuth, accuracy: 1e-9)
            // Downwards, and still well over the horizon at the end.
            XCTAssertLessThan(last.elevation, first.elevation)
            XCTAssertGreaterThan(last.elevation, 5 * degree)
            for progress in stride(from: 0.0, through: 1, by: 0.1) {
                let head = star.direction(at: progress)
                XCTAssertEqual(head.east * head.east + head.north * head.north + head.up * head.up, 1, accuracy: 1e-9)
                // The tail follows the head along its streak.
                XCTAssertGreaterThanOrEqual(star.tailDirection(at: progress).elevation, head.elevation - 1e-9)
            }
            XCTAssertEqual(star.tailDirection(at: 0.1), star.direction(at: 0))
        }
    }

    func testItLastsAMomentFlaringUpAndFadingAway() {
        let star = ShootingStar(start: start, duration: 1, azimuth: 0, elevation: 0.8, length: 0.3, slant: 0.2)
        XCTAssertNil(star.progress(at: start.addingTimeInterval(-0.1)))
        XCTAssertEqual(star.progress(at: start), 0)
        XCTAssertEqual(star.progress(at: start.addingTimeInterval(0.5)) ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertNil(star.progress(at: start.addingTimeInterval(1)))

        XCTAssertEqual(ShootingStar.brightness(at: 0), 0)
        XCTAssertEqual(ShootingStar.brightness(at: 1), 0)
        XCTAssertEqual(ShootingStar.brightness(at: 0.3), 1)
        for progress in stride(from: 0.01, to: 1, by: 0.01) {
            XCTAssertGreaterThan(ShootingStar.brightness(at: progress), 0, "at \(progress)")
            XCTAssertLessThanOrEqual(ShootingStar.brightness(at: progress), 1, "at \(progress)")
        }
    }
}
