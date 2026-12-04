/// Worksheet color indices and RGB values from the Minitab 22.6 palette.
public enum ConditionalFormatPalette {
    public static func pickerIndex(for commandNumber: Int) -> Int? {
        sessionToPicker.indices.contains(commandNumber) ? sessionToPicker[commandNumber] : nil
    }

    public static func rgb(for pickerIndex: Int) -> UInt32? {
        pickerToRGB.indices.contains(pickerIndex) ? pickerToRGB[pickerIndex] : nil
    }

    public static var pickerIndices: Range<Int> { pickerToRGB.indices }

    private static let sessionToPicker = [
        25, 16, 27, 61, 88, 81, 103, 50, 26, 69, 86, 72,
        97, 56, 19, 21, 16, 17, 18, 19, 20, 21, 23, 25,
        26, 27, 29, 30, 31, 32, 33, 34, 36, 37, 38, 40,
        41, 42, 43, 44, 46, 47, 48, 49, 50, 52, 53, 54,
        56, 57, 58, 59, 60, 62, 63, 65, 66, 67, 68, 69,
        70, 71, 72, 73, 76, 77, 78, 79, 80, 81, 83, 84,
        86, 87, 88, 89, 91, 92, 94, 95, 96, 97, 98, 99,
        100, 101, 103, 104, 96, 107, 31, 109, 33, 34, 70, 113,
        69, 115, 116, 60, 86, 119, 88, 121, 93, 94, 16, 17,
        18, 19, 20, 21, 22, 24, 28, 35, 39, 45, 51, 55,
        61, 64, 74, 75, 82, 85, 90, 93, 102, 105, 27, 57,
        50, 91, 88, 103, 136, 137, 138, 139, 140, 141, 142,
    ]

    private static let pickerToRGB: [UInt32] = [
        0xffffff, 0x000000, 0xce0000, 0x43dc43, 0x1212e4, 0x3bdddf, 0xd62bdc, 0xffec48, 0x931313,
        0x00841f, 0x0a0873, 0x097373, 0x9112b6, 0xa69933, 0x808080, 0xcccccc, 0x000000, 0x333333,
        0x515151, 0x808080, 0x999999, 0xcccccc, 0xdddddd, 0xe5e5e5, 0xf5f5f5, 0xffffff, 0x931313,
        0xce0000, 0x8d404a, 0xcd6600, 0xa4510f, 0xc74542, 0xe56768, 0xed9696, 0xeed7d1, 0xfaf0f1,
        0x66320a, 0xd38547, 0xcf8703, 0xf69707, 0xfcca43, 0xe79f64, 0xff82aa, 0xffcc99, 0xefebe4,
        0xf9f2e8, 0x97593a, 0xe18446, 0xf9a526, 0xe8c671, 0xffec48, 0xd8cb65, 0xffff92, 0xfcfcca,
        0xf6e8d0, 0xfdfdf0, 0xa69933, 0xd3c123, 0x51b15b, 0x9dbc40, 0xa7e5bc, 0x43dc43, 0x37f137,
        0xdbf7c4, 0xe4f1d6, 0xf1f9f1, 0x0a2f04, 0x457a44, 0x8aa638, 0x00841f, 0x034e13, 0x799c62,
        0x097373, 0xbcd7d2, 0x5cbe9f, 0xc9e96a, 0x0054a6, 0x277c94, 0x46c2e1, 0x82c0ff, 0x65c2c2,
        0x3bdddf, 0xa8efe5, 0xdaf9f9, 0xbfd3ec, 0xebedfa, 0x0a0873, 0x3c55be, 0x1212e4, 0x431c86,
        0x3985e4, 0x4d6ebf, 0xd1c8f5, 0x7da7d9, 0xbddbe6, 0xf3f0fc, 0x5e0c12, 0x9112b6, 0x4c395a,
        0x373366, 0x754dbd, 0x57156c, 0xaf76ad, 0xd62bdc, 0xb36e67, 0xedaaed, 0x5e0c12, 0x921d1e,
        0xc74542, 0xe56768, 0xed9696, 0xeed7d1, 0x034e13, 0x006a00, 0x00841f, 0x51b15a, 0x80cd8f,
        0xa7e5bc, 0x0a0873, 0x0e0dab, 0x1212e4, 0x245ee3, 0x7da7d9, 0xbddbe6, 0x000000, 0x333333,
        0x515151, 0x808080, 0x999999, 0xcccccc, 0xce0000, 0xe18446, 0xffec48, 0xbcd7d2, 0x1212e4,
        0xd62bdc, 0xe1894e, 0x7e4563, 0xd1c02a, 0x606872, 0xe8a8b8, 0x5d7f5c, 0xd55d7f,
    ]
}
