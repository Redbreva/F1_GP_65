import Foundation

/// Period-inspired 1965 Grand Prix team liveries (all fictional marques).
/// Each marque has a balanced, distinct performance profile (strengths & trade-offs,
/// not strictly faster overall) so rivals feel genuinely varied on straights, braking, and bends.
public enum TeamLivery: Int, CaseIterable, Sendable {
    case caledonia = 0  // Deep British Racing Green + yellow stripe (Player marque)
    case rossetti = 1   // Italian Racing Red + cream stripe
    case bourne = 2     // Deep Slate Green + orange nose
    case surrey = 3     // Racing Green + twin white stripes
    case austral = 4    // Bottle Green + gold stripe
    case belge = 5      // Royal Navy + yellow stripe

    public var teamName: String {
        switch self {
        case .caledonia: return "Team Caledonia"
        case .rossetti: return "Scuderia Rossetti"
        case .bourne: return "Bourne Motor Racing"
        case .surrey: return "Surrey Works"
        case .austral: return "Austral Racing"
        case .belge: return "Ecurie Ardenne"
        }
    }

    public var chassisName: String {
        switch self {
        case .caledonia: return "Caledonia 33 V8"
        case .rossetti: return "Rossetti 158 V8"
        case .bourne: return "Bourne P65 V8"
        case .surrey: return "Surrey T75 V8"
        case .austral: return "Austral BT12 V8"
        case .belge: return "Ardenne R4 V8"
        }
    }

    /// Relative strength multipliers (all average ~1.00 — different character, not just quicker!).
    public var straightScale: Double {
        switch self {
        case .caledonia: return 0.990
        case .rossetti:  return 1.045 // screaming top end
        case .bourne:    return 1.010
        case .surrey:    return 0.975
        case .austral:   return 0.985
        case .belge:     return 1.025 // long-legged straight-line grunt
        }
    }

    public var cornerScale: Double {
        switch self {
        case .caledonia: return 1.035 // razor-sharp chassis balance
        case .rossetti:  return 0.975
        case .bourne:    return 1.000
        case .surrey:    return 1.020
        case .austral:   return 1.030 // nimble mid-corner agility
        case .belge:     return 0.970
        }
    }

    public var accelScale: Double {
        switch self {
        case .caledonia: return 1.000
        case .rossetti:  return 1.030
        case .bourne:    return 1.000
        case .surrey:    return 0.990
        case .austral:   return 1.010
        case .belge:     return 1.020
        }
    }

    public var brakeScale: Double {
        switch self {
        case .caledonia: return 1.010
        case .rossetti:  return 0.990
        case .bourne:    return 1.040 // late braking confidence
        case .surrey:    return 1.030
        case .austral:   return 1.000
        case .belge:     return 0.980
        }
    }

    public var bodyRGB: (UInt8, UInt8, UInt8) {
        switch self {
        case .caledonia: return (11, 56, 25)  // authentic dark British Racing Green
        case .rossetti: return (188, 28, 24)
        case .bourne: return (14, 48, 38)
        case .surrey: return (22, 74, 42)
        case .austral: return (16, 56, 32)
        case .belge: return (28, 52, 122)
        }
    }

    public var stripeRGB: (UInt8, UInt8, UInt8) {
        switch self {
        case .caledonia: return (238, 198, 44)
        case .rossetti: return (242, 240, 232)
        case .bourne: return (232, 118, 34)
        case .surrey: return (240, 240, 236)
        case .austral: return (216, 178, 58)
        case .belge: return (238, 212, 62)
        }
    }

    /// Subtle per-marque exhaust pitch/resonance multiplier so rival cars sound distinct.
    public var engineCharacter: Double {
        switch self {
        case .caledonia: return 1.00
        case .rossetti: return 1.08  // slightly higher shriek
        case .bourne: return 1.04
        case .surrey: return 0.96
        case .austral: return 0.98
        case .belge: return 1.02
        }
    }
}

public struct DriverProfile: Sendable {
    public let id: Int
    public let name: String
    public let shortCode: String
    public let carNumber: Int
    public let livery: TeamLivery
    /// Base pace rating (0.86..1.03) — scales AI corner/straight target speed.
    public let skill: Double
    public let isPlayer: Bool
}

public enum RaceClass: Int, CaseIterable, Sendable {
    case novice = 0
    case amateur = 1
    case professional = 2

    public var displayName: String {
        switch self {
        case .novice: return "NOVICE"
        case .amateur: return "AMATEUR"
        case .professional: return "PROFESSIONAL"
        }
    }

    public var aiPaceScale: Double {
        switch self {
        case .novice: return 0.87
        case .amateur: return 0.94
        case .professional: return 1.00
        }
    }
}

public enum FictionalGrid {
    /// 20-car 1965 Grand Prix grid (index 0 = Player in Team Caledonia #4; 1..19 = fictional rivals).
    public static func makeGrid(playerName: String) -> [DriverProfile] {
        let pName = playerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "A. FRASER" : playerName.uppercased()
        let pShort = String(pName.split(separator: " ").last ?? Substring(pName)).prefix(3).uppercased()
        let rivals: [(String, String, Int, TeamLivery, Double)] = [
            ("G. HENDERSON", "HEN", 2, .bourne, 1.01),
            ("L. FERRARO", "FER", 6, .rossetti, 1.00),
            ("D. CALDWELL", "CAL", 8, .austral, 0.995),
            ("H. MCLENNAN", "MCL", 10, .surrey, 0.99),
            ("P. MOREAU", "MOR", 12, .bourne, 0.985),
            ("E. BELLINI", "BEL", 14, .rossetti, 0.98),
            ("R. WHITAKER", "WHI", 16, .caledonia, 0.975),
            ("N. HARGREAVES", "HAR", 18, .surrey, 0.97),
            ("K. LINDQVIST", "LIN", 20, .austral, 0.965),
            ("T. BEAUMONT", "BEA", 22, .belge, 0.96),
            ("F. DELACROIX", "DEL", 24, .rossetti, 0.955),
            ("B. PEMBERTON", "PEM", 26, .bourne, 0.95),
            ("C. ASHWORTH", "ASH", 28, .surrey, 0.942),
            ("J. VAN DER BERG", "VDB", 30, .belge, 0.935),
            ("W. KERR", "KER", 32, .austral, 0.928),
            ("M. CONTI", "CON", 34, .rossetti, 0.92),
            ("O. FINLAY", "FIN", 36, .belge, 0.91),
            ("S. RADCLIFFE", "RAD", 38, .surrey, 0.90),
            ("I. MACKAY", "MAC", 40, .belge, 0.89),
        ]
        var list: [DriverProfile] = [
            DriverProfile(id: 0, name: pName, shortCode: String(pShort), carNumber: 4, livery: .caledonia, skill: 1.0, isPlayer: true)
        ]
        for (i, r) in rivals.enumerated() {
            list.append(DriverProfile(id: i + 1, name: r.0, shortCode: r.1, carNumber: r.2, livery: r.3, skill: r.4, isPlayer: false))
        }
        return list
    }
}
