import F1GP65Core

enum ShortcutAction: Int {
    case playOrResume = 1
    case pause = 2
    case sound = 3
    case pits = 4
    case racingLine = 5
    case trackMap = 6
    case demo = 7
    case controlMode = 8
    case endOrRetire = 9
    case fullScreen = 10
    case tracks = 11
    case cleanHUD = 12
    case camera = 13
    case starter = 14
}

struct ShortcutItem {
    let keyBadge: String
    let title: String
    let status: String
    let action: ShortcutAction
    let active: Bool
    let enabled: Bool
}

/// Context-aware British Racing Green & Brass shortcut bar displaying actual keyboard
/// shortcuts instead of BBC-era F1–F12 labels.
enum AppStrip {
    static func items(sim: GameSim, hasController: Bool, joystick: Bool, fullScreen: Bool) -> [ShortcutItem] {
        let onTrack = sim.screen == .racing
        let driving = onTrack && !sim.demoActive
        let inQual = onTrack && sim.phase == .qualifying
        let inPractice = onTrack && sim.phase == .practice

        func item(_ key: String, _ title: String, _ status: String = "", action: ShortcutAction, active: Bool = false, enabled: Bool = true) -> ShortcutItem {
            ShortcutItem(keyBadge: key, title: title, status: status, action: action, active: active && enabled, enabled: enabled)
        }

        return [
            item(onTrack ? "P" : "SPC", !onTrack ? "START" : (sim.paused ? "RESUME" : "PAUSE"),
                 sim.paused ? "PAUSED" : "", action: onTrack ? .pause : .playOrResume,
                 active: sim.paused, enabled: onTrack ? driving : true),
            item("T/Y", "STARTER", sim.player.engineRunning ? "ON" : "OFF",
                 action: .starter, active: sim.player.engineRunning, enabled: driving),
            item("V", "CAMERA", "", action: .camera, enabled: onTrack),
            item("R", "LINE", sim.lineMode.shortLabel, action: .racingLine, active: sim.lineMode != .off, enabled: inPractice),
            item("M", "MAP", sim.showMap ? "ON" : "OFF", action: .trackMap, active: sim.showMap, enabled: onTrack),
            item("ESC", "PITS", "", action: .pits, enabled: onTrack),
            item("F12", "CLEAN", sim.cleanHUD ? "ON" : "OFF", action: .cleanHUD, active: sim.cleanHUD, enabled: onTrack),
            item("F7", "DEMO", sim.demoActive ? "STOP" : "RUN", action: .demo, active: sim.demoActive, enabled: sim.screen == .title || sim.screen == .tracks || onTrack),
            item("F3", "SOUND", sim.soundOn ? "ON" : "OFF", action: .sound, active: sim.soundOn),
            item("F8", "INPUT", joystick ? "PAD" : "KEYS", action: .controlMode, active: joystick, enabled: hasController),
            item("F9", inQual ? "TO RACE" : "FINISH", "", action: .endOrRetire, enabled: onTrack),
            item("F11", "TRACKS", "", action: .tracks, enabled: sim.screen != .tracks),
            item("⌘F", "FULL", fullScreen ? "ON" : "", action: .fullScreen, active: fullScreen),
        ]
    }
}
