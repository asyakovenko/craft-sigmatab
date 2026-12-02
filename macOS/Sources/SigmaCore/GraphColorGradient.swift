public enum GraphColorGradient: Int, CaseIterable {
    case descending = -1, diverging, ascending

    public var label: String {
        switch self {
        case .descending: "От больших к меньшим"
        case .diverging: "Расходящийся"
        case .ascending: "От меньших к большим"
        }
    }
}
