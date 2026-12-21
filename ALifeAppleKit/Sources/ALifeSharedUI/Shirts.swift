import SwiftUI
#if os(macOS)
import AppKit

/// A colour as the platform has it: `NSColor` on a Mac, `UIColor` on an
/// iPhone and iPad. The lot paints with it, and the panels show the
/// characters' shirts in it.
public typealias PlatformColor = NSColor
#else
import UIKit

/// A colour as the platform has it: `NSColor` on a Mac, `UIColor` on an
/// iPhone and iPad. The lot paints with it, and the panels show the
/// characters' shirts in it.
public typealias PlatformColor = UIColor
#endif

extension PlatformColor {
    /// A colour written as `#RRGGBB`, or `nil` if it isn't one.
    public convenience init?(hex: String) {
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : Substring(hex)
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    /// The shirts for characters the server gives no colour, by slot.
    private static let spareShirts: [PlatformColor] = [
        PlatformColor(red: 0.85, green: 0.35, blue: 0.3, alpha: 1),
        PlatformColor(red: 0.95, green: 0.65, blue: 0.2, alpha: 1),
        PlatformColor(red: 0.3, green: 0.7, blue: 0.65, alpha: 1),
        PlatformColor(red: 0.8, green: 0.45, blue: 0.75, alpha: 1),
        PlatformColor(red: 0.5, green: 0.5, blue: 0.55, alpha: 1),
    ]

    /// A character's shirt: the colour the server gives it as `#RRGGBB`, or
    /// else a spare one for the character's slot. The lot and the panels all
    /// pick it here, so a character looks the same in each.
    public static func shirt(hex: String?, slot: Int) -> PlatformColor {
        hex.flatMap { PlatformColor(hex: $0) } ?? spareShirts[slot % spareShirts.count]
    }
}
