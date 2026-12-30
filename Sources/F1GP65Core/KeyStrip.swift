import Foundation

/// Button descriptors for the shared F1-F12 bottom key strip (BBCGameKit style).
/// Note: No Classic mode toggle — F1 GP 65 is Hi-Res only! F12 toggles Clean View (HUD/mirrors).
public struct StripButton: Sendable {
    public let keyCap: String
    public let label1: String
    public let label2: String
    public let enabled: Bool
    public let activeOn: Bool

    public init(keyCap: String, label1: String, label2: String = "", enabled: Bool = true, activeOn: Bool = false) {
        self.keyCap = keyCap
        self.label1 = label1
        self.label2 = label2
        self.enabled = enabled
        self.activeOn = activeOn
    }
}

public enum StripLayout {
    public static func buttonAt(_ xNorm: Float, _ yNorm: Float, count: Int = 12) -> Int? {
        guard yNorm >= 0 && yNorm <= 1 && xNorm >= 0 && xNorm <= 1 else { return nil }
        let idx = Int(xNorm * Float(count))
        return (0..<count).contains(idx) ? idx : nil
    }
}
