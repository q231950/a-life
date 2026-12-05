import Foundation

/// A shooting star: a short, bright streak with a fading tail, slanting
/// down across the night sky for a moment.
public struct ShootingStar: Equatable, Sendable {
    /// When it flashed out.
    public var start: Date
    /// How long it lasts, in seconds.
    public var duration: TimeInterval
    /// Where it starts in the sky, round the horizon and over it, in
    /// radians (see `SkyDirection.azimuth` and `.elevation`).
    public var azimuth: Double
    public var elevation: Double
    /// How far across the sky it streaks, in radians.
    public var length: Double
    /// Which way it slants from straight down, in radians: 0 falls straight
    /// down, positive slants towards a growing azimuth, negative the other
    /// way.
    public var slant: Double

    /// How long a shooting star lasts, in seconds.
    public static let durations: ClosedRange<TimeInterval> = 0.5...1.5
    /// How high in the sky one starts, in radians: well over the horizon.
    public static let elevations: ClosedRange<Double> = (30 * .pi / 180)...(70 * .pi / 180)
    /// How far one streaks, in radians.
    public static let lengths: ClosedRange<Double> = (10 * .pi / 180)...(22 * .pi / 180)
    /// How far one slants from straight down, either way, in radians, so
    /// they all fall more or less downwards.
    public static let greatestSlant: Double = 70 * .pi / 180
    /// How long its tail is, as a share of its whole streak.
    public static let tail: Double = 0.35

    public init(start: Date, duration: TimeInterval, azimuth: Double, elevation: Double, length: Double, slant: Double) {
        self.start = start
        self.duration = duration
        self.azimuth = azimuth
        self.elevation = elevation
        self.length = length
        self.slant = slant
    }

    /// A shooting star flashing out at `date`, somewhere in the sky, going
    /// some way more or less downwards.
    public static func random<Generator: RandomNumberGenerator>(at date: Date, using generator: inout Generator) -> ShootingStar {
        ShootingStar(
            start: date,
            duration: .random(in: durations, using: &generator),
            azimuth: .random(in: 0..<(2 * .pi), using: &generator),
            elevation: .random(in: elevations, using: &generator),
            length: .random(in: lengths, using: &generator),
            slant: .random(in: -greatestSlant...greatestSlant, using: &generator)
        )
    }

    /// How far along its streak it is at `date`, from 0 as it flashes out
    /// to 1 as it goes, or `nil` before or after.
    public func progress(at date: Date) -> Double? {
        let elapsed = date.timeIntervalSince(start)
        guard elapsed >= 0, elapsed < duration else { return nil }
        return elapsed / duration
    }

    /// Where its head is in the sky once it is `progress` of the way along.
    public func direction(at progress: Double) -> SkyDirection {
        let down = length * cos(slant) * progress
        let across = length * sin(slant) * progress
        let height = elevation - down
        // Across the sky by `across`, which takes more azimuth higher up.
        let round = azimuth + across / max(0.2, cos(height))
        return SkyDirection(east: cos(height) * sin(round), north: cos(height) * cos(round), up: sin(height))
    }

    /// Where the end of its tail is once it is `progress` of the way along:
    /// at its start until the tail has grown out.
    public func tailDirection(at progress: Double) -> SkyDirection {
        direction(at: max(0, progress - Self.tail))
    }

    /// How bright it is once it is `progress` of the way along, from 0 to 1:
    /// flaring up quickly and fading away towards the end.
    public static func brightness(at progress: Double) -> Double {
        guard progress > 0, progress < 1 else { return 0 }
        return smoothstep(0, 0.15, progress) * (1 - smoothstep(0.55, 1, progress))
    }
}

/// When the shooting stars fly: now and then, every 10 to 40 seconds or so,
/// while the stars are well out, and never by day.
public struct ShootingStars: Equatable, Sendable {
    /// How long it is from one shooting star to the next, in seconds.
    public static let gaps: ClosedRange<TimeInterval> = 10...40
    /// How clearly the stars must show (`Sky.starlight`) for one to fly.
    public static let leastStarlight: Double = 0.5

    /// The shooting star in the sky, if there is one.
    public private(set) var current: ShootingStar?
    /// When the next one flies, once the stars are out.
    public private(set) var next: Date?

    public init() {}

    /// Brings the shooting stars up to `date`, with the stars showing as
    /// clearly as `starlight`, and returns the one in the sky, if any. The
    /// first flies a gap after the stars are out, and each next one a gap
    /// after the last flashed out; while the stars are faint, none flies
    /// and none is due, though one already in the sky finishes.
    public mutating func update<Generator: RandomNumberGenerator>(
        at date: Date,
        starlight: Double,
        using generator: inout Generator
    ) -> ShootingStar? {
        if let star = current, star.progress(at: date) == nil {
            current = nil
        }
        guard starlight >= Self.leastStarlight else {
            next = nil
            return current
        }
        guard let due = next else {
            next = date.addingTimeInterval(.random(in: Self.gaps, using: &generator))
            return current
        }
        if date >= due, current == nil {
            current = ShootingStar.random(at: date, using: &generator)
            next = date.addingTimeInterval(.random(in: Self.gaps, using: &generator))
        }
        return current
    }
}

/// 0 up to `low`, 1 from `high`, and an S-curve in between.
private func smoothstep(_ low: Double, _ high: Double, _ value: Double) -> Double {
    let t = max(0, min(1, (value - low) / (high - low)))
    return t * t * (3 - 2 * t)
}
