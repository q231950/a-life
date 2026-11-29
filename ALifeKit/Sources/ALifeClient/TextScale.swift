import Foundation

/// How big the app's words are, as a share of their usual size: 1 is as
/// they come, 1.5 half as big again. On a Mac, Command-Plus and
/// Command-Minus step it up and down through `levels`, and Command-0 puts
/// it back to `normal`. Everything written in the app follows it, the
/// panels and the names over the characters and the buildings, except the
/// a*life sign on top of the office, which is part of the building.
public enum TextScale {
    /// The sizes the words step through, smallest first.
    public static let levels: [Double] = [0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2]
    /// The usual size.
    public static let normal: Double = 1
    /// Where the app keeps the size between launches, in its user defaults.
    public static let storageKey = "textScale"

    /// The smallest and the biggest the words can be.
    public static var range: ClosedRange<Double> { levels[0]...levels[levels.count - 1] }

    /// `scale` kept within `range`; anything that isn't a number at all is
    /// the usual size.
    public static func clamped(_ scale: Double) -> Double {
        guard scale.isFinite else { return normal }
        return min(max(scale, range.lowerBound), range.upperBound)
    }

    /// The next size up from `scale`, or the biggest if it is there already.
    public static func bigger(than scale: Double) -> Double {
        let scale = clamped(scale)
        return levels.first { $0 > scale + tolerance } ?? range.upperBound
    }

    /// The next size down from `scale`, or the smallest if it is there
    /// already.
    public static func smaller(than scale: Double) -> Double {
        let scale = clamped(scale)
        return levels.last { $0 < scale - tolerance } ?? range.lowerBound
    }

    /// Whether the words can get any bigger than `scale`.
    public static func canGrow(_ scale: Double) -> Bool {
        clamped(scale) < range.upperBound - tolerance
    }

    /// Whether the words can get any smaller than `scale`.
    public static func canShrink(_ scale: Double) -> Bool {
        clamped(scale) > range.lowerBound + tolerance
    }

    /// Whether `scale` is the usual size.
    public static func isNormal(_ scale: Double) -> Bool {
        abs(clamped(scale) - normal) < tolerance
    }

    /// How close two sizes are to count as the same, so a size stored as
    /// 1.1000000001 still steps on to 1.25.
    private static let tolerance = 0.001
}
