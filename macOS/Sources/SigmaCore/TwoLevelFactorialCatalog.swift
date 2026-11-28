extension TwoLevelFactorial {
    // Stock generators and blocking schemes from the Minitab 22 design catalog.
    static let stock: [Int: [Int: Stock]] = [
        2: [
            4: Stock(generators: [], blocks: [2: ["AB"]]),
        ],
        3: [
            4: Stock(generators: ["AB"], blocks: [:]),
            8: Stock(generators: [], blocks: [2: ["ABC"], 4: ["AB", "AC"]]),
        ],
        4: [
            8: Stock(generators: ["ABC"], blocks: [2: ["AB"], 4: ["AB", "AC"]]),
            16: Stock(generators: [], blocks: [2: ["ABCD"], 4: ["BC", "ABD"], 8: ["AB", "BC", "CD"]]),
        ],
        5: [
            8: Stock(generators: ["AB", "AC"], blocks: [2: ["BC"]]),
            16: Stock(generators: ["ABCD"], blocks: [2: ["AB"], 4: ["AB", "AC"], 8: ["AB", "AC", "AD"]], alternatives: [8: ["ABC"]]),
            32: Stock(generators: [], blocks: [2: ["ABCDE"], 4: ["ABC", "CDE"], 8: ["AC", "BD", "ADE"], 16: ["AB", "AC", "CD", "DE"]]),
        ],
        6: [
            8: Stock(generators: ["AB", "AC", "BC"], blocks: [2: ["BE"]]),
            16: Stock(generators: ["ABC", "BCD"], blocks: [2: ["ACD"], 4: ["AE", "ACD"], 8: ["AB", "BC", "BF"]]),
            32: Stock(generators: ["ABCDE"], blocks: [2: ["ABF"], 4: ["BC", "ABF"], 8: ["AD", "BC", "ABF"], 16: ["AB", "BC", "CD", "DE"]]),
            64: Stock(generators: [], blocks: [2: ["ABCDEF"], 4: ["ABCF", "ABDE"], 8: ["ACE", "ADF", "BCF"], 16: ["AD", "BE", "CE", "ABF"], 32: ["AB", "BC", "CD", "DE", "EF"]]),
        ],
        7: [
            8: Stock(generators: ["AB", "AC", "BC", "ABC"], blocks: [:]),
            16: Stock(generators: ["ABC", "BCD", "ACD"], blocks: [2: ["ABD"], 4: ["AB", "AC"], 8: ["AB", "AC", "AD"]]),
            32: Stock(generators: ["ABCD", "ABDE"], blocks: [2: ["CDE"], 4: ["CF", "CDE"], 8: ["AB", "AD", "CG"]]),
            64: Stock(generators: ["ABCDEF"], blocks: [2: ["CDE"], 4: ["ACF", "CDE"], 8: ["ACF", "ADG", "CDE"], 16: ["AB", "AC", "EF", "EG"]]),
            128: Stock(generators: [], blocks: [2: ["ABCDEFG"], 4: ["ABDE", "ABCFG"], 8: ["ABC", "AFG", "DEF"], 16: ["ABE", "ADG", "CDE", "EFG"], 32: ["AC", "BD", "CE", "DF", "ABG"], 64: ["AB", "BC", "CD", "DE", "EF", "FG"]]),
        ],
        8: [
            16: Stock(generators: ["BCD", "ACD", "ABC", "ABD"], blocks: [2: ["AB"], 4: ["AB", "AC"], 8: ["AB", "AC", "AD"]]),
            32: Stock(generators: ["ABC", "ABD", "BCDE"], blocks: [2: ["ABE"], 4: ["EH", "ABE"], 8: ["AB", "AC", "BD"]]),
            64: Stock(generators: ["ABCD", "ABEF"], blocks: [2: ["ACE"], 4: ["ACE", "BDF"], 8: ["BC", "FH", "BDF"], 16: ["BC", "DE", "FH", "BDF"]]),
            128: Stock(generators: ["ABCDEFG"], blocks: [2: ["ABCD"], 4: ["ABCD", "ABEF"], 8: ["ABCD", "ABEF", "BCEG"], 16: ["BF", "DE", "ABG", "AEH"], 32: ["AC", "BD", "BF", "DE", "AEH"]]),
        ],
        9: [
            16: Stock(generators: ["ABC", "BCD", "ACD", "ABD", "ABCD"], blocks: [2: ["AB"], 4: ["AB", "AC"]]),
            32: Stock(generators: ["BCDE", "ACDE", "ABDE", "ABCE"], blocks: [2: ["AEF"], 4: ["AB", "CD"], 8: ["AB", "AC", "CD"]]),
            64: Stock(generators: ["ABCD", "ACEF", "CDEF"], blocks: [2: ["BCE"], 4: ["ABF", "ACJ"], 8: ["AD", "AH", "BDE"], 16: ["AC", "AD", "AJ", "BF"]]),
            128: Stock(generators: ["ACDFG", "BCEFG"], blocks: [2: ["CDEJ"], 4: ["ABFJ", "CDEJ"], 8: ["ACF", "AHJ", "BCJ"], 16: ["AE", "CG", "BCJ", "BDE"]]),
        ],
        10: [
            16: Stock(generators: ["ABC", "BCD", "ACD", "ABD", "ABCD", "AB"], blocks: [2: ["AC"], 4: ["AD", "AG"]]),
            32: Stock(generators: ["ABCD", "ABCE", "ABDE", "ACDE", "BCDE"], blocks: [2: ["AB"], 4: ["AB", "BC"], 8: ["AB", "AC", "AH"]]),
            64: Stock(generators: ["BCDF", "ACDF", "ABDE", "ABCE"], blocks: [2: ["AGJ"], 4: ["CD", "AGJ"], 8: ["AG", "CJ", "CK"], 16: ["AC", "AG", "CJ", "CK"]]),
            128: Stock(generators: ["ABCG", "BCDE", "ACDF"], blocks: [2: ["ADG"], 4: ["ADG", "BDF"], 8: ["AEH", "AGK", "CDH"], 16: ["BH", "EG", "JK", "ADG"]]),
        ],
        11: [
            16: Stock(generators: ["ABC", "BCD", "ACD", "ABD", "ABCD", "AB", "AC"], blocks: [2: ["AD"], 4: ["AE", "AH"]]),
            32: Stock(generators: ["ABC", "BCD", "CDE", "ACD", "ADE", "BDE"], blocks: [2: ["ABD"], 4: ["AK", "ABD"], 8: ["AB", "AC", "AD"]]),
            64: Stock(generators: ["CDE", "ABCD", "ABF", "BDEF", "ADEF"], blocks: [2: ["AHJ"], 4: ["FL", "AHJ"], 8: ["CD", "CE", "DL"], 16: ["AB", "AC", "AE", "AF"]]),
            128: Stock(generators: ["ABCG", "BCDE", "ACDF", "ABCDEFG"], blocks: [2: ["ADJ"], 4: ["ADJ", "BFH"], 8: ["ADJ", "AHL", "BFH"], 16: ["BC", "DF", "GL", "BFH"]]),
        ],
        12: [
            16: Stock(generators: ["ABC", "ABD", "ACD", "BCD", "ABCD", "AB", "AC", "AD"], blocks: [2: ["AG"], 4: ["AF", "AG"]]),
            32: Stock(generators: ["ACE", "ACD", "ABD", "ABE", "CDE", "ABCDE", "ADE"], blocks: [2: ["ABC"], 4: ["DG", "DH"], 8: ["AB", "AC", "AD"]]),
            64: Stock(generators: ["DEF", "ABC", "BCDE", "BCDF", "ABEF", "ACEF"], blocks: [2: ["ABM"], 4: ["AB", "AC"], 8: ["AB", "AC", "BM"], 16: ["AB", "AD", "BE", "BM"]]),
            128: Stock(generators: ["ACDG", "ABCD", "BCFG", "ABDEFG", "CDEF"], blocks: [2: ["ACF"], 4: ["BG", "BJ"], 8: ["BG", "BJ", "AGM"], 16: ["BG", "BJ", "FM", "AGM"]]),
        ],
        13: [
            16: Stock(generators: ["ABC", "ABD", "ACD", "BCD", "ABCD", "AB", "AC", "AD", "BC"], blocks: [2: ["AG"]]),
            32: Stock(generators: ["ACE", "BCE", "ABC", "CDE", "ABCDE", "ABE", "ACD", "ADE"], blocks: [2: ["ABD"], 4: ["CG", "GH"], 8: ["AB", "AC", "AD"]]),
            64: Stock(generators: ["ABC", "DEF", "BCDF", "BCDE", "ABEF", "ACEF", "BCEF"], blocks: [2: ["AB"], 4: ["AB", "AC"], 8: ["AB", "AC", "AN"], 16: ["AB", "AD", "BE", "BM"]]),
            128: Stock(generators: ["DEFG", "BCEG", "BCDFG", "ABDEF", "ACEF", "ABC"], blocks: [2: ["ADE"], 4: ["AB", "AC"], 8: ["AB", "AC", "AGK"], 16: ["AB", "AC", "ABM", "AGK"]]),
        ],
        14: [
            16: Stock(generators: ["ABC", "ABD", "ACD", "BCD", "ABCD", "AB", "AC", "AD", "BC", "BD"], blocks: [2: ["AG"]]),
            32: Stock(generators: ["ABC", "ABD", "ABE", "ACD", "ACE", "ADE", "BCD", "BCE", "BDE"], blocks: [2: ["ACL"], 4: ["AB", "ACL"], 8: ["AC", "AL", "AO"]]),
            64: Stock(generators: ["BEF", "BCF", "DEF", "CEF", "BCE", "CDF", "ACDE", "BCDEF"], blocks: [2: ["ABC"], 4: ["BC", "BE"], 8: ["BC", "BE", "BG"], 16: ["AB", "BC", "BE", "BG"]]),
            128: Stock(generators: ["EFG", "BCFG", "BCEG", "ABEF", "ACEF", "BCDEF", "ABC"], blocks: [2: ["ADE"], 4: ["AB", "AC"], 8: ["AB", "AC", "BM"], 16: ["AB", "AC", "BM", "DG"]]),
        ],
        15: [
            16: Stock(generators: ["ABC", "ABD", "ACD", "BCD", "ABCD", "AB", "AC", "AD", "BC", "BD", "CD"], blocks: [:]),
            32: Stock(generators: ["ABC", "ABD", "ABE", "ACD", "ACE", "ADE", "BCD", "BCE", "BDE", "CDE"], blocks: [2: ["ABP"], 4: ["AB", "BP"], 8: ["AB", "AD", "AK"]]),
            64: Stock(generators: ["ABC", "ABD", "ABE", "BCDE", "ACF", "ADF", "AEF", "CDEF", "ABCDEF"], blocks: [2: ["ABL"], 4: ["AM", "ABL"], 8: ["AB", "AC", "AD"], 16: ["AB", "AC", "AD", "AE"]]),
            128: Stock(generators: ["ABFG", "ACDEF", "BEF", "ABCEG", "CDFG", "ACDEG", "EFG", "ABDEFG"], blocks: [2: ["ADE"], 4: ["EG", "GP"], 8: ["EG", "GP", "OP"], 16: ["BO", "EG", "GP", "OP"]]),
        ],
    ]
}
