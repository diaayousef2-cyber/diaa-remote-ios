import Foundation

setvbuf(stdout, nil, _IONBF, 0)

var failures = 0, checks = 0

func check(_ good: Bool, _ what: @autoclosure () -> String = "", file: String = #fileID, line: Int = #line) {
  checks += 1
  if good { return }
  failures += 1
  print("FAILED \(file):\(line) \(what())")
}

func equal<T: Equatable>(_ a: T, _ b: T, file: String = #fileID, line: Int = #line) {
  check(a == b, "\(a) is not \(b)", file: file, line: line)
}

func throwsError(_ what: String, file: String = #fileID, line: Int = #line, _ work: () throws -> Void) {
  do { try work() } catch { return check(true) }
  check(false, "accepted: \(what)", file: file, line: line)
}

/// Lets the main thread's queue run until something holds.
@discardableResult func wait(_ seconds: Double = 5, until good: () -> Bool = { false }) -> Bool {
  let end = Date().addingTimeInterval(seconds)
  while !good() {
    if Date() > end { return false }
    _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002))
  }
  return true
}

/// The same numbers every run.
struct Dice: RandomNumberGenerator {
  var state: UInt64
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}

let begun = Date()
func group(_ name: String, _ tests: () -> Void) {
  let before = checks, start = Date()
  tests()
  print("\(name): \(checks - before) checks, \(Int(Date().timeIntervalSince(start) * 1000)) ms")
}

group("wire", wireTests)
group("login", loginTests)
group("radio", radioTests)
group("models", modelTests)
group("session", sessionTests)
group("panels", panelTests)
group("trips", tripTests)
group("places", placeTests)
group("home", homeTests)
group("rules", ruleTests)
group("health", healthTests)
group("voice", voiceTests)
group("demo car", demoTests)
print(failures == 0 ? "All \(checks) checks passed in \(Int(Date().timeIntervalSince(begun))) s" : "\(failures) of \(checks) checks FAILED")
exit(failures == 0 ? 0 : 1)
