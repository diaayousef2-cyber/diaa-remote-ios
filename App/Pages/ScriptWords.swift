import SwiftUI

/// The functions of the car's script language as pictures, and as phrases that fit into a sentence.
/// (source/docs/AUTOMATION_SCRIPTING.md, "Function reference")
enum ScriptWords {
  struct Look {
    let title: String
    let symbol: String
    let tint: Color
  }

  static let actions: [String: Look] = [
    "SetSignal": Look(title: "Set a signal", symbol: "slider.horizontal.3", tint: .dAccent),
    "RunCommand": Look(title: "Run a command", symbol: "terminal.fill", tint: .dMuted),
    "Shell": Look(title: "Run a shell command", symbol: "terminal.fill", tint: .dMuted),
    "Toggle": Look(title: "Flip a variable", symbol: "arrow.left.arrow.right", tint: .dMuted),
    "Delay": Look(title: "Wait", symbol: "hourglass", tint: .dMuted),
    "WaitUntil": Look(title: "Wait until", symbol: "hourglass", tint: .dMuted),
    "ResetCycles": Look(title: "Start the cycles again", symbol: "arrow.counterclockwise", tint: .dMuted),
    "Broadcast": Look(title: "Send a broadcast", symbol: "megaphone.fill", tint: .dBlue),
    "Tap": Look(title: "Tap the screen", symbol: "hand.tap.fill", tint: .dPurple),
    "SendKey": Look(title: "Press a key", symbol: "keyboard", tint: .dPurple),
    "LaunchApp": Look(title: "Open an app", symbol: "square.grid.2x2.fill", tint: .dBlue),
    "GoHome": Look(title: "Go to the home screen", symbol: "house.fill", tint: .dBlue),
    "BlindSpot": Look(title: "Switch the blind spot cameras", symbol: "video.fill", tint: .dDanger),
    "ThemePlaylist": Look(title: "Change the theme playlist", symbol: "paintpalette.fill", tint: .dPurple),
    "ShowMessage": Look(title: "Show a message", symbol: "text.bubble.fill", tint: .dBlue),
    "Log": Look(title: "Write to the log", symbol: "square.and.pencil", tint: .dMuted),
    "PlaySound": Look(title: "Play a sound", symbol: "speaker.wave.2.fill", tint: .dAmber),
    "Ask": Look(title: "Ask a question", symbol: "questionmark.bubble.fill", tint: .dBlue),
    "PlayOutside": Look(title: "Play a sound outside", symbol: "speaker.wave.3.fill", tint: .dAmber),
    "StopOutside": Look(title: "Stop the sounds outside", symbol: "speaker.slash.fill", tint: .dAmber),
    "OutsideMic": Look(title: "Switch the outside microphone", symbol: "mic.fill", tint: .dAmber),
    "DrivingSound": Look(title: "Change the driving sound", symbol: "car.side.fill", tint: .dAmber),
    "WifiConnect": Look(title: "Join Wi-Fi", symbol: "wifi", tint: .dBlue),
    "WeatherUpdate": Look(title: "Update the weather", symbol: "cloud.sun.fill", tint: .dSky),
    "Charging": Look(title: "Pause or resume charging", symbol: "bolt.fill", tint: .dElectric),
    "ChargeLimit": Look(title: "Set the charge limit", symbol: "battery.75percent", tint: .dElectric),
    "DoNow": Look(title: "Start an automation", symbol: "play.fill", tint: .dAccent),
    "RunAutomation": Look(title: "Run an automation", symbol: "play.fill", tint: .dAccent),
    "StopAutomation": Look(title: "Stop an automation", symbol: "stop.fill", tint: .dDanger),
    "EnableAutomation": Look(title: "Switch an automation on", symbol: "checkmark.circle.fill", tint: .dSuccess),
    "DisableAutomation": Look(title: "Switch an automation off", symbol: "xmark.circle.fill", tint: .dDanger),
    "ToggleAutomation": Look(title: "Flip an automation", symbol: "switch.2", tint: .dAccent),
    "FaceScan": Look(title: "Switch the face scan", symbol: "faceid", tint: .dPurple),
    "SetSeat": Look(title: "Move the seat", symbol: "carseat.left.fill", tint: .dHeat),
    "SetControl": Look(title: "Switch a control", symbol: "switch.2", tint: .dAccent),
    "Reject": Look(title: "Say no", symbol: "nosign", tint: .dDanger),
  ]

  /// Also for functions added to the car later: their own name in words.
  static func look(_ name: String) -> Look {
    if let known = actions[name] { return known }
    let words = name.replacingOccurrences(
      of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
    return Look(title: words.isEmpty ? "Action" : words, symbol: "gearshape.fill", tint: .dAccent)
  }

  /// "Line 7: …" as the compiler and the log write it.
  static func line(in message: String) -> Int? {
    guard let at = message.range(of: #"(?i)\bline \d+"#, options: .regularExpression) else { return nil }
    return Int(message[at].filter(\.isNumber))
  }
}
