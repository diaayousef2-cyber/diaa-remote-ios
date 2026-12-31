import Foundation

/// The owner's switches as they are called in the car. No request moves one: a page only says where it is.
enum OwnerSwitch {
  private static let names: [String: (name: String, part: String)] = [
    "talk": ("Talk through the car", "Voice and sound"), "listen": ("Listen to the cabin", "Voice and sound"),
    "sounds": ("Sounds outside", "Voice and sound"), "screen": ("See the screen", "What devices may use"),
    "cameras": ("Watch the cameras", "What devices may use"), "touch": ("Touch and type", "What devices may use"),
    "location": ("Open locations", "What devices may use"),
  ]

  /// One line on how to turn it on; "" for something without a switch.
  static func line(_ name: String) -> String {
    names[name].map { "Turn on “\($0.name)” in DiaaTool on the car: Remote, \($0.part)." } ?? ""
  }
}
