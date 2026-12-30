import BBCFrame
import F1GP65Core

/// F1-F12 bottom key strip matching the house style of Mark's games.
/// Note: NO Classic BBC toggle — F1 GP 65 is Hi-Res only! F12 toggles Clean View.
enum AppStrip {
    static func buttons(sim: GameSim, hasController: Bool, joystick: Bool, fullScreen: Bool) -> [StripButton] {
        let onTrack = sim.screen == .racing
        let driving = onTrack && !sim.demoActive
        let inQual = onTrack && sim.phase == .qualifying
        let inPractice = onTrack && sim.phase == .practice

        func key(_ n: Int, _ title: String, _ status: String = "", on: Bool = false, enabled: Bool = true) -> StripButton {
            StripButton(keyCap: "F\(n)", label1: title, label2: status, enabled: enabled, activeOn: on && enabled)
        }
        func toggle(_ n: Int, _ title: String, _ on: Bool, enabled: Bool = true) -> StripButton {
            key(n, title, on ? "ON" : "OFF", on: on, enabled: enabled)
        }

        return [
            key(1, !onTrack ? "PLAY" : (sim.paused ? "RESUME" : "PLAYING"), on: onTrack && !sim.paused),
            key(2, "PAUSE", sim.paused ? "ON" : "", on: sim.paused, enabled: driving),
            toggle(3, "SOUND", sim.soundOn),
            key(4, "PITS", enabled: onTrack),
            key(5, "LINE", sim.lineMode.shortLabel, on: sim.lineMode != .off, enabled: inPractice),
            toggle(6, "MAP", sim.showMap, enabled: onTrack),
            key(7, "DEMO", sim.demoActive ? "STOP" : "WATCH", on: sim.demoActive, enabled: sim.screen == .title || sim.screen == .tracks || onTrack),
            key(8, "CONTROL", joystick ? "PAD" : "KEYS", on: joystick, enabled: hasController),
            key(9, inQual ? "END QUAL" : "RETIRE", inQual ? "TO RACE" : "", enabled: onTrack),
            key(10, "FULLSCRN", on: fullScreen),
            key(11, "TRACKS", enabled: sim.screen != .tracks),
            toggle(12, "CLEAN", sim.cleanHUD, enabled: onTrack),
        ]
    }

    static func look(_ btns: [StripButton], hover: Int? = nil) -> StripLook {
        StripLook(keys: btns.map {
            StripKey(label: $0.keyCap, title: $0.label1, status: $0.label2, state: !$0.enabled ? .dim : $0.activeOn ? .on : .normal)
        }, hover: hover)
    }
}
