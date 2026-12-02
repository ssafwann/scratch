import AppKit
import SwiftUI

struct NotePalette {
    let paper: Color
    let ink: Color
    let accent: Color
    private let selectionTint: Double

    var composerTint: Color { accent.opacity(0.85) }

    func selectionColors(ink textColor: NSColor) -> (background: NSColor, foreground: NSColor) {
        guard let paper = NSColor(paper).usingColorSpace(.sRGB),
              let accent = NSColor(accent).usingColorSpace(.sRGB),
              let text = textColor.usingColorSpace(.sRGB) else {
            return (.selectedTextBackgroundColor, .selectedTextColor)
        }
        func blend(_ paper: CGFloat, _ accent: CGFloat) -> CGFloat {
            paper + (accent - paper) * selectionTint
        }
        let background = NSColor(srgbRed: blend(paper.redComponent, accent.redComponent),
                                 green: blend(paper.greenComponent, accent.greenComponent),
                                 blue: blend(paper.blueComponent, accent.blueComponent), alpha: 1)
        let backgroundLuminance = Self.luminance(background)
        let textLuminance = Self.luminance(text)
        let contrast = (max(backgroundLuminance, textLuminance) + 0.05)
            / (min(backgroundLuminance, textLuminance) + 0.05)
        if contrast >= 4.5 { return (background, textColor) }

        // During appearance transitions, the interpolated ink can lose contrast.
        let blackContrast = (backgroundLuminance + 0.05) / 0.05
        let whiteContrast = 1.05 / (backgroundLuminance + 0.05)
        return (background, blackContrast >= whiteContrast ? .black : .white)
    }

    private static let colors: [(lightPaper: UInt32, darkPaper: UInt32, lightAccent: UInt32, darkAccent: UInt32)] = [
        (0xE6F1FB, 0x042C53, 0x0C447C, 0xB5D4F4), // Blue
        (0xE1F5EE, 0x04342C, 0x085041, 0x9FE1CB), // Green
        (0xEEEDFE, 0x26215C, 0x3C3489, 0xCECBF6), // Purple
        (0xFBEAF0, 0x4B1528, 0x72243E, 0xF4C0D1), // Pink
        (0xFAEEDA, 0x412402, 0x633806, 0xFAC775), // Yellow
        (0xFAECE7, 0x4A1B0C, 0x712B13, 0xF5C4B3)  // Orange
    ]

    static func forList(at index: Int, darkness: Double) -> NotePalette {
        let colors = colors[index]
        return NotePalette(
            paper: mix(colors.lightPaper, colors.darkPaper, darkness),
            ink: mix(colors.darkPaper, colors.lightPaper, darkness),
            accent: mix(colors.lightAccent, colors.darkAccent, darkness),
            selectionTint: 0.18 + 0.13 * darkness
        )
    }

    private static func luminance(_ color: NSColor) -> CGFloat {
        func linear(_ channel: CGFloat) -> CGFloat {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
            + 0.0722 * linear(color.blueComponent)
    }

    private static func mix(_ light: UInt32, _ dark: UInt32, _ darkness: Double) -> Color {
        func channel(_ shift: Int) -> Double {
            let start = Double((light >> shift) & 255)
            let end = Double((dark >> shift) & 255)
            return (start + (end - start) * darkness) / 255
        }
        return Color(red: channel(16), green: channel(8), blue: channel(0))
    }
}
