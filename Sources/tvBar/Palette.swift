import SwiftUI

/// tvBar's single signature identity ("Cursor Buddy"):
/// #FAF3E0 cream paper · #2C2C2C charcoal ink · #4A90E2 pointer blue · #2E7D32 forest green
struct TVBarPalette {
    static let signature = TVBarPalette()

    let background = Color(hex: 0xFAF3E0)
    let card = Color(hex: 0xF3EBD6)
    let border = Color(hex: 0xDFD4BA)
    let control = Color(hex: 0xE8DEC5)
    let controlHover = Color(hex: 0xDDD1B4)
    let text = Color(hex: 0x2C2C2C)
    let secondaryText = Color(hex: 0x55524C)
    let mutedText = Color(hex: 0x807A70)
    let accent = Color(hex: 0x4A90E2)
    let accentHover = Color(hex: 0x3D82D4)
    let accentText = Color(hex: 0xFAF3E0)
    let good = Color(hex: 0x2E7D32)
    let warning = Color(hex: 0xC97A16)
    let critical = Color(hex: 0xC0392B)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}
