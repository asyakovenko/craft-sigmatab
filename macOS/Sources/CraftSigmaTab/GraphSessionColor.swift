import SwiftUI

enum GraphSessionColor {
    // Minitab Session Commands, page 1255.
    private static let rgb: [Int: UInt32] = [
        16: 0x000000, 17: 0x313031, 18: 0x5A5D5A, 19: 0x808080, 20: 0xA0A0A4,
        21: 0xC6C3C6, 22: 0xE2E2E2, 23: 0xFFFFFF, 24: 0x840000, 25: 0xFF0000,
        26: 0xE76500, 27: 0xC04040, 28: 0xCE244A, 29: 0xFF6563, 30: 0xE0A0C0,
        31: 0xFFEBEB, 32: 0x604000, 33: 0xC08040, 34: 0xC0A000, 35: 0xFFD363,
        36: 0xFF965A, 37: 0xE08080, 38: 0xFFCF9C, 39: 0xF1ECE2, 40: 0x9C3000,
        41: 0xE06000, 42: 0xFF9A00, 43: 0xFFCB39, 44: 0xFFFF00, 45: 0xFFFF9C,
        46: 0xFFFFCE, 47: 0xFFECCC, 48: 0x808000, 49: 0xC0C040, 50: 0x39B639,
        51: 0xA0C000, 52: 0x63CF63, 53: 0x00FF00, 54: 0xC0DCC0, 55: 0xEBFFEB,
        56: 0x004000, 57: 0x406040, 58: 0x60A040, 59: 0x008000, 60: 0x40A080,
        61: 0x60A080, 62: 0x008284, 63: 0x60C0C0, 64: 0x0065CE, 65: 0x008EB5,
        66: 0x00CCFF, 67: 0x9CCFFF, 68: 0x40C0C0, 69: 0x00FFFF, 70: 0xCCFFFF,
        71: 0xE6F0FF, 72: 0x000084, 73: 0x31309C, 74: 0x0000FF, 75: 0x6330FF,
        76: 0x0080C0, 77: 0x9C9AFF, 78: 0xA6CAF0, 79: 0xE6E6FF, 80: 0x6B0010,
        81: 0x840084, 82: 0xA04080, 83: 0x606080, 84: 0xA040C0, 85: 0xC02080,
        86: 0xFF00FF, 87: 0xFF148C, 112: 0xD7DCD7, 113: 0xFFFCFF, 114: 0xFD3E64,
        115: 0xFFFCFF, 116: 0xF09732, 117: 0xFFF8F8, 118: 0xFFFF53, 119: 0xFFFFF8,
        120: 0x64FF64, 121: 0xF0FFF0, 122: 0x2AD095, 123: 0x6DE775, 124: 0x95FCFF,
        125: 0xFFFCFF, 126: 0x4B97FF, 127: 0x8DBFFF, 128: 0xAF22D8, 129: 0xFF84AE,
    ]

    static func color(_ code: Int) -> Color? {
        guard let value = rgb[code] else { return nil }
        return Color(red: Double((value >> 16) & 255) / 255,
                     green: Double((value >> 8) & 255) / 255,
                     blue: Double(value & 255) / 255)
    }
}
