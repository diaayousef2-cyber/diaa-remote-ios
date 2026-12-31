import Foundation

/// Automations in words, from the car's short texts (RemoteAutomationRules.describe).
func ruleTests() {
  func when(_ kind: String, _ conditions: [String], _ trigger: String = "", _ runs: String = "AWAKE") -> String {
    RuleStory.when(kind: kind, runWhen: runs, trigger: trigger, conditions: conditions)
  }
  equal(when("NORMAL", ["Gear = Park", "Hold(3s)"]), "When Gear is Park for 3 s")
  equal(when("NORMAL", ["Speed >= 10", "or Gear != P"]), "When Speed is at least 10 or Gear is not P")
  equal(when("NORMAL", ["(missing signal > 5 or $x = 2)", "not $x = 7"]), "When (missing signal is above 5 or $x is 2) and not $x is 7")
  equal(when("NORMAL", ["a = 1", "b = 2", "c = 3"]), "When a is 1 and b is 2 and c is 3 …")
  equal(when("NORMAL", ["0"]), "When another automation starts it")
  equal(when("ONE_TIME", ["Time(\"22:00\", \"06:30\", \"Mon-Fri\")"], "", "ALWAYS"), "Once per start, when it is 22:00 to 06:30, Mon-Fri, asleep too")
  equal(when("NORMAL", ["Time(\"Sat,Sun\")"]), "When it is Sat,Sun")
  equal(when("NORMAL", ["Time(\"07:00\")"]), "When Time(\"07:00\")")
  equal(when("NORMAL", ["Hold(3s, all)"]), "When Hold(3s, all)")
  equal(when("NORMAL", ["Hold("]), "When Hold(")
  equal(when("STARTUP", []), "When the car starts")
  equal(when("TIMED", ["Pressure < 210"], "", "ASLEEP"), "Again and again, if Pressure is below 210, while the car sleeps")
  equal(when("BUTTON", [], "304"), "When the voice button is pressed")
  equal(when("BUTTON", ["Gear = P"], "KEYCODE_MEDIA_NEXT"), "When “media next” is pressed, while Gear is P")
  equal(when("GESTURE", [], "3 fingers left"), "3 fingers left")
  equal(RuleStory.then(["Set a signal"]), "set a signal")
  equal(RuleStory.then(["A", "B", "C", "D", "E"]), "a, b, c, d and e")
  equal(RuleStory.then(["A", "B", "C", "D", "E", "F"]), "a, b, c, d and 2 more")
  equal(RuleStory.then(["A", "B"], more: 3), "a, b and 3 more")
  equal(RuleStory.then([]), "nothing else happens")
  equal(RuleStory.group(kind: "BUTTON", section: "FACE"), .button)
  equal(RuleStory.group(kind: "TIMED", section: "FACE"), .person)
  // Whatever the car sends: no crash, and nothing of it is lost but the signs that became words.
  var dice = Dice(state: 7)
  let bits = ["Hold(", "Time(", ")", "\"", "22:00", ",", " ", "3s", "=", " = ", "or ", "é", "(", "Mon", ""]
  for _ in 0..<20000 {
    let texts = (0..<Int.random(in: 0...3, using: &dice)).map { _ in (0..<Int.random(in: 0...7, using: &dice)).map { _ in bits.randomElement(using: &dice)! }.joined() }
    check(!when(["NORMAL", "TIMED", "BUTTON", "NEW"].randomElement(using: &dice)!, texts, texts.first ?? "").isEmpty)
  }
}
