import SwiftUI

struct NotePalette {
    let paper: Color
    let ink: Color
    let accent: Color

    var composerTint: Color { accent.opacity(0.85) }

    private static let colors: [(lightPaper: UInt32, darkPaper: UInt32, lightAccent: UInt32, darkAccent: UInt32)] = [
        (0xEEEDFE, 0x26215C, 0x3C3489, 0xCECBF6),
        (0xE1F5EE, 0x04342C, 0x085041, 0x9FE1CB),
        (0xFAECE7, 0x4A1B0C, 0x712B13, 0xF5C4B3),
        (0xFAEEDA, 0x412402, 0x633806, 0xFAC775),
        (0xFBEAF0, 0x4B1528, 0x72243E, 0xF4C0D1),
        (0xE6F1FB, 0x042C53, 0x0C447C, 0xB5D4F4)
    ]

    static func forList(at index: Int, darkness: Double) -> NotePalette {
        let colors = colors[index]
        return NotePalette(
            paper: mix(colors.lightPaper, colors.darkPaper, darkness),
            ink: mix(colors.darkPaper, colors.lightPaper, darkness),
            accent: mix(colors.lightAccent, colors.darkAccent, darkness)
        )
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
