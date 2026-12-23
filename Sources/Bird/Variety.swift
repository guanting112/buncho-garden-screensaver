/// Colour varieties, numbered as in the shaders.
enum Variety: Int, CaseIterable {
    case white, silver, sakura, cream
    /// Cocks sing and dance.
    var male: Bool { self == .silver || self == .sakura }
    /// What each of them likes to do more, or less, than the others.
    var taste: [String: Float] {
        switch self {
        case .white: return ["preen": 1.7, "chirp": 0.5, "drink": 1.2, "bathe": 1.8]
        case .silver: return ["chirp": 1.7, "stretch": 1.4]
        case .sakura: return ["hop": 1.6, "peck": 1.3, "rest": 0.5]
        case .cream: return ["rest": 1.8, "hop": 0.7, "chirp": 0.6]
        }
    }
}
