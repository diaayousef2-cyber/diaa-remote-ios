import Foundation
import Observation

// The car's diagnostics as this app holds them: one object per section, one property per field, so that a
// change redraws only what shows it. Nothing here judges: levels, words and warnings are the car's own.

enum HealthSection: String, CaseIterable, Identifiable, Hashable {
  case overview, faults, units, battery, tyres, engine, service, consumption, headUnit
  var id: String { rawValue }
  /// Also told over Bluetooth, in short.
  var short: Bool { self == .overview || self == .faults }
}

enum HealthLevel: String { case good, warn, bad, info, none }

/// Whether a part was read, and whether the car has it at all.
enum HealthState: String {
  case unread, none, ok
  /// A curve that is there and zero all along.
  case zero
}

/// Where a fault code, or a unit with its codes, stands. The order is from calm to urgent.
enum FaultState: String, Comparable, CaseIterable {
  case unknown, silent, fine, history, stored, pending, active
  private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
  static func < (a: FaultState, b: FaultState) -> Bool { a.rank < b.rank }
}

/// What is kept of a message: enough for any car, and an end for a broken one.
enum HealthLimit {
  static let codes = 400, units = 300, cells = 512, points = 4096, days = 400, lines = 200, gone = 100, stories = 8, text = 4000
}

extension Dictionary where Key == String, Value == Any {
  /// A text; nil when it is null, empty or something else.
  fileprivate func words(_ key: String) -> String? {
    let text = str(key)
    return text.isEmpty ? nil : text.count > HealthLimit.text ? String(text.prefix(HealthLimit.text)) : text
  }
  fileprivate func say(_ key: String) -> String { words(key) ?? "" }
  fileprivate func sayings(_ key: String, _ most: Int = HealthLimit.lines) -> [String] {
    texts(key).prefix(most).map { String($0.prefix(HealthLimit.text)) }
  }
  /// Milliseconds since 1970 as a date.
  fileprivate func when(_ key: String) -> Date? {
    whole(key).flatMap { $0 > 0 && $0 < 100_000_000_000_000 ? Date(timeIntervalSince1970: Double($0) / 1000) : nil }
  }
  fileprivate func count(_ key: String) -> Int { Swift.max(0, int(key)) }
  fileprivate func choice<T: RawRepresentable>(_ key: String, _ other: T) -> T where T.RawValue == String { T(rawValue: str(key)) ?? other }
  /// An object, or nil when it is null or missing.
  fileprivate func object(_ key: String) -> Row? { self[key] as? Row }
  /// A list's numbers with its gaps.
  fileprivate func numbers(_ key: String, _ most: Int) -> [Double?] {
    ((self[key] as? [Any]) ?? []).prefix(most).map { ["v": $0].num("v") }
  }
  fileprivate func list<T>(_ key: String, _ most: Int, _ make: (Row) -> T?) -> [T] {
    Array(rows(key).lazy.compactMap(make).prefix(most))
  }
  /// The same, without a second one of the same name.
  fileprivate func named<T: Identifiable>(_ key: String, _ most: Int, _ make: (Row) -> T?) -> [T] {
    var seen = Set<T.ID>()
    return rows(key).lazy.compactMap(make).filter { seen.insert($0.id).inserted }.prefix(most).map { $0 }
  }
}

// MARK: - The job

struct HealthJob: Equatable {
  var asleep = false
  var running = false
  /// This phone started it.
  var yours = false
  var following = false
  var name = "", what = ""
  var done = 0, total = 0

  init() {}
  init(_ row: Row) {
    asleep = row.flag("asleep")
    running = row.flag("running")
    yours = row.flag("yours")
    following = row.flag("following")
    name = row.say("job")
    what = row.say("what")
    total = row.count("total")
    done = total > 0 ? Swift.min(row.count("done"), total) : row.count("done")
  }
  var part: Double { total > 0 ? Double(done) / Double(total) : 0 }
}

struct HealthNotice: Equatable {
  let text: String
  let level: HealthLevel
  init(_ text: String, _ level: HealthLevel) {
    self.text = text
    self.level = level
  }
  init?(_ row: Row?) {
    guard let row, let text = row.words("text") else { return nil }
    self.init(text, row.choice("level", .info))
  }
}

struct HealthLine: Equatable, Identifiable {
  let label: String, value: String
  let warn: Bool
  var id: String { label }
  init?(_ row: Row) {
    guard let label = row.words("label") else { return nil }
    self.label = label
    value = row.words("value") ?? "—"
    warn = row.flag("warn")
  }
}

// MARK: - Sections

/// A section's fields as last told. A whole message replaces all of them, else only those it has.
class HealthPart {
  private(set) final var row = Row()

  final func read(_ data: Row, whole: Bool) {
    let told = whole ? data : row.merging(data) { $1 }
    row = told
    show(told) { whole || data[$0] != nil }
  }
  final func forget() { read([:], whole: true) }

  /// Takes over the fields that were told; `has` says which.
  func show(_ row: Row, _ has: (String) -> Bool) {}
}

@Observable final class HealthOverview: HealthPart {
  enum Verdict: String { case unknown, fine, look, fault }
  struct Answer: Equatable {
    let level: Verdict
    let title: String, detail: String
  }
  struct Issue: Equatable, Identifiable {
    let id: Int
    let section: HealthSection?
    let level: HealthLevel
    let title: String, detail: String
    /// Only for a fault.
    let fault: String?
  }
  struct Glance: Equatable, Identifiable {
    let section: HealthSection
    let title: String, detail: String
    let warn: Bool
    var id: String { section.rawValue }
  }

  private(set) var answer: Answer?
  private(set) var readAt: Date?
  private(set) var checkAt: Date?
  private(set) var fresh = false
  private(set) var issues = [Issue]()
  private(set) var glance = [Glance]()

  override func show(_ row: Row, _ has: (String) -> Bool) {
    if has("verdict") {
      let next = row.object("verdict").flatMap { one in one.words("title").map { Answer(level: one.choice("level", .unknown), title: $0, detail: one.say("detail")) } }
      if answer != next { answer = next }
    }
    if has("readAt"), readAt != row.when("readAt") { readAt = row.when("readAt") }
    if has("checkAt"), checkAt != row.when("checkAt") { checkAt = row.when("checkAt") }
    if has("fresh"), fresh != row.flag("fresh") { fresh = row.flag("fresh") }
    if has("issues") {
      let next: [Issue] = row.rows("issues").prefix(HealthLimit.lines).enumerated().compactMap { i, one in
        guard let title = one.words("title") else { return nil }
        let fault = one.words("module").flatMap { module in one.words("code").map { FaultCode.key(module, $0) } }
        return Issue(
          id: i, section: HealthSection(rawValue: one.str("section")), level: one.choice("level", .none), title: title,
          detail: one.say("detail"), fault: fault)
      }
      if issues != next { issues = next }
    }
    if has("glance") {
      let next: [Glance] = row.named("glance", HealthLimit.lines) { one in
        guard let section = HealthSection(rawValue: one.str("section")), let title = one.words("title") else { return nil }
        return Glance(section: section, title: title, detail: one.say("detail"), warn: one.flag("warn"))
      }
      if glance != next { glance = next }
    }
  }
}

struct FaultCode: Equatable, Identifiable {
  struct Manual: Equatable {
    let text: String
    let original: String?
    /// unit, inferred, exact, same or variant
    let sure: String
    let source: String
  }
  /// Beside the earlier reads of the same unit; the first has none to compare with.
  enum Trend: String { case first, new, still, back }

  let module: String, unit: String, area: String, code: String
  let state: FaultState
  let title: String, meaning: String, advice: String
  /// What usually brings it.
  let cause: String?
  /// A message was missed, not a part.
  let contact: Bool
  let lamp: Bool
  let trend: Trend
  /// The oldest read without a gap that has it like this.
  let since: Date?
  /// Only for one that came back: the last read that had it.
  let before: Date?
  /// A contact that failed just after the car started, when units are still waking up.
  let early: Bool
  /// The story of the report that tells it; nil when it stands alone.
  let story: String?
  let failure: String?
  let status: String?
  let seen: Int
  let firstAt: Date?
  let manual: [Manual]
  /// unread, or what its unit was found to have kept with it.
  let moment: String

  static func key(_ module: String, _ code: String) -> String { module + " " + code }
  var id: String { Self.key(module, code) }

  init?(_ row: Row) {
    guard let module = row.words("module"), let code = row.words("code") else { return nil }
    self.module = module
    self.code = code
    unit = row.words("unit") ?? "Unit 0x" + module
    area = row.say("area")
    // A state this app does not know is told like a stored one: neither alarming nor lost.
    let told: FaultState = row.choice("state", .stored)
    state = told < .history ? .stored : told
    title = row.words("title") ?? code
    meaning = row.say("meaning")
    advice = row.say("advice")
    cause = row.words("cause")
    contact = row.flag("contact")
    lamp = row.flag("lamp")
    trend = row.choice("trend", .first)
    since = row.when("since")
    before = row.when("before")
    early = row.flag("early")
    story = row.words("story")
    failure = row.words("failure")
    status = row.words("status")
    seen = row.count("seen")
    firstAt = row.when("firstAt")
    manual = row.list("manual", 20) { one in
      one.words("text").map { Manual(text: $0, original: one.words("original"), sure: one.say("sure"), source: one.say("source")) }
    }
    moment = row.words("moment") ?? "unread"
  }
}

/// One read of the control units: the last one, or an earlier one.
struct FaultReport: Equatable {
  struct Counts: Equatable { let active: Int, pending: Int, stored: Int, history: Int }
  struct Units: Equatable { let total: Int, answered: Int, clean: Int, silent: Int, notAsked: Int }
  /// Codes with one harmless cause, told once.
  struct Story: Equatable, Identifiable {
    /// restart, rear, contact, mobile, or one this app does not know
    let id: String
    let state: FaultState
    let title: String, words: String, cause: String, advice: String
    let codes: Int
  }
  /// A code an earlier read had and this one, though the unit answered, does not.
  struct Gone: Equatable, Identifiable {
    let module: String, unit: String, code: String, title: String
    let lastAt: Date?
    /// It did not go by itself.
    let erased: Bool
    var id: String { FaultCode.key(module, code) }
  }

  var state = HealthState.unread
  var readAt: Date?
  var fresh = false
  var kind = ""
  var counts: Counts?
  var units: Units?
  var codes = [FaultCode]()
  /// Codes that are not in the list.
  var left = 0
  var silent = [String]()
  var stories = [Story]()
  var gone = [Gone]()

  init() {}
  init(_ row: Row) {
    state = row.choice("state", .unread)
    readAt = row.when("readAt")
    fresh = row.flag("fresh")
    kind = row.say("kind")
    counts = row.object("counts").map { Counts(active: $0.count("active"), pending: $0.count("pending"), stored: $0.count("stored"), history: $0.count("history")) }
    units = row.object("units").map {
      Units(total: $0.count("total"), answered: $0.count("answered"), clean: $0.count("clean"), silent: $0.count("silent"), notAsked: $0.count("notAsked"))
    }
    codes = row.named("codes", HealthLimit.codes, FaultCode.init)
    left = row.count("left") + Swift.max(0, row.rows("codes").count - HealthLimit.codes)
    silent = row.sayings("silent")
    stories = row.named("stories", HealthLimit.stories) { one in
      guard let id = one.words("story"), let title = one.words("title") else { return nil }
      return Story(
        id: id, state: one.choice("state", .stored), title: title, words: one.say("words"), cause: one.say("cause"), advice: one.say("advice"),
        codes: one.count("codes"))
    }
    gone = row.named("gone", HealthLimit.gone) { one in
      guard let module = one.words("module"), let code = one.words("code") else { return nil }
      return Gone(
        module: module, unit: one.words("unit") ?? "Unit 0x" + module, code: code, title: one.words("title") ?? code, lastAt: one.when("lastAt"),
        erased: one.flag("erased"))
    }
  }

  /// The codes in this state that no story tells.
  func alone(_ state: FaultState) -> [FaultCode] {
    let told = Set(stories.map(\.id))
    return codes.filter { $0.state == state && !($0.story.map(told.contains) ?? false) }
  }
  func codes(of story: Story) -> [FaultCode] { codes.filter { $0.story == story.id } }
}

@Observable final class HealthFaults: HealthPart {
  struct Past: Equatable, Identifiable {
    /// The very number the car gave: it is asked for with it.
    let id: Int
    let kind: String
    let state: FaultState
    let codes: Int
  }
  private(set) var report = FaultReport()
  private(set) var reads = [Past]()

  override func show(_ row: Row, _ has: (String) -> Bool) {
    if ["state", "readAt", "fresh", "kind", "counts", "units", "codes", "left", "silent", "stories", "gone"].contains(where: has) {
      let next = FaultReport(row)
      if report != next { report = next }
    }
    if has("reads") {
      let next: [Past] = row.named("reads", 50) { one in
        one.count("at") > 0 ? Past(id: one.int("at"), kind: one.say("kind"), state: one.choice("state", .unknown), codes: one.count("codes")) : nil
      }
      if reads != next { reads = next }
    }
  }

  /// A code of the last read, by module and code.
  func code(_ id: String) -> FaultCode? { report.codes.first { $0.id == id } }
}

@Observable final class HealthUnits: HealthPart {
  struct Area: Equatable, Identifiable {
    /// powertrain, battery, chassis, body, assist, cabin or other
    let id: String
    let name: String, words: String
    let state: FaultState
    let units: Int
  }
  struct Unit: Equatable, Identifiable {
    let id: String
    let name: String, words: String
    /// It says itself what it is, or the car's app knows.
    let named: Bool
    let note: String?, ownName: String?, software: String?
    let area: String
    let state: FaultState
    let seenAt: Date?
  }
  private(set) var readAt: Date?
  private(set) var fresh = false
  private(set) var areas = [Area]()
  private(set) var units = [Unit]()

  override func show(_ row: Row, _ has: (String) -> Bool) {
    if has("readAt"), readAt != row.when("readAt") { readAt = row.when("readAt") }
    if has("fresh"), fresh != row.flag("fresh") { fresh = row.flag("fresh") }
    if has("areas") {
      let next: [Area] = row.named("areas", 40) { one in
        one.words("area").map { Area(id: $0, name: one.words("name") ?? $0, words: one.say("words"), state: one.choice("state", .unknown), units: one.count("units")) }
      }
      if areas != next { areas = next }
    }
    if has("units") {
      let next: [Unit] = row.named("units", HealthLimit.units) { one in
        one.words("module").map {
          Unit(
            id: $0, name: one.words("name") ?? "Unit 0x" + $0, words: one.say("words"), named: one.flag("named"), note: one.words("note"),
            ownName: one.words("ownName"), software: one.words("software"), area: one.words("area") ?? "other",
            state: one.choice("state", .unknown), seenAt: one.when("seenAt"))
        }
      }
      if units != next { units = next }
    }
  }
}

@Observable final class HealthBattery: HealthPart {
  struct Pack: Equatable {
    var state = HealthState.unread
    var soc: Double?, volts: Double?, amps: Double?, soh: Double?, coldest: Double?, hottest: Double?, aux: Double?
    var warn = Set<String>()
    init() {}
    init(_ row: Row) {
      state = row.choice("state", .unread)
      soc = row.num("soc")
      volts = row.num("volts")
      amps = row.num("amps")
      soh = row.num("soh")
      coldest = row.num("coldest")
      hottest = row.num("hottest")
      aux = row.num("aux")
      warn = Set(row.sayings("warn", 20))
    }
    /// What the battery gives, in kW; below zero it takes.
    var power: Double? {
      guard let volts, let amps else { return nil }
      return volts * amps / 1000
    }
    /// Less than this is rest.
    static let rest = 0.3
  }
  struct Stream: Equatable {
    enum State: String { case off, starting, live, waiting, failed }
    var state = State.off
    var have = 0, need = 0
    var why: String?
    init() {}
    init(_ row: Row) {
      state = row.choice("state", .off)
      have = row.count("have")
      need = row.count("need")
      why = row.words("why")
    }
  }
  struct Cells: Equatable {
    /// By number: the first is cell 1. All in mV.
    let mv: [Double?]
    let read: Int
    let min: Double, max: Double, middle: Double, average: Double, sum: Double, spread: Double
    let even: String
    let warn: Bool
    let lowest: [Int], highest: [Int], odd: [Int]
    let lowestCount: Int, highestCount: Int
    let oddWords: String?
    init?(_ row: Row) {
      mv = row.numbers("mv", HealthLimit.cells)
      guard let low = row.num("min"), let high = row.num("max"), low <= high, mv.contains(where: { $0 != nil }) else { return nil }
      min = low
      max = high
      middle = row.num("middle") ?? (low + high) / 2
      average = row.num("average") ?? middle
      sum = row.num("sum") ?? 0
      spread = row.num("spread") ?? high - low
      read = row.count("read")
      even = row.say("even")
      warn = row.flag("warn")
      let count = mv.count
      func cells(_ key: String) -> [Int] { row.ints(key).filter { (1...count).contains($0) } }
      lowest = cells("lowest")
      highest = cells("highest")
      odd = cells("odd")
      lowestCount = row.count("lowestCount")
      highestCount = row.count("highestCount")
      oddWords = row.words("oddWords")
    }
  }
  struct Probes: Equatable {
    let celsius: [Double?]
    let read: Int
    let min: Double, max: Double
    init?(_ row: Row) {
      celsius = row.numbers("celsius", 200)
      guard let low = row.num("min"), let high = row.num("max"), low <= high, celsius.contains(where: { $0 != nil }) else { return nil }
      min = low
      max = high
      read = row.count("read")
    }
  }
  struct Module: Equatable, Identifiable {
    let line: HealthLine
    let low: Double?, high: Double?
    var id: String { line.label }
  }
  struct Controller: Equatable {
    var state = HealthState.unread
    var at: Date?
    var lines = [HealthLine]()
    var modules = [Module]()
    init() {}
    init(_ row: Row) {
      state = row.choice("state", .unread)
      at = row.when("at")
      lines = row.named("lines", HealthLimit.lines, HealthLine.init)
      modules = row.named("modules", HealthLimit.lines) { one in HealthLine(one).map { Module(line: $0, low: one.num("low"), high: one.num("high")) } }
    }
  }
  /// The whole battery's resistance, measured by the car on each recorded drive.
  struct Strength: Equatable {
    struct Drive: Equatable, Identifiable {
      let id: Int
      let at: Date
      let milliohms: Double, celsius: Double
    }
    let at: Date?
    let milliohms: Double, celsius: Double
    let words: String, note: String
    /// The middle of earlier drives with a battery as warm; nil while there are too few.
    let usual: Double?
    /// Oldest first, the last one included.
    let drives: [Drive]
    init?(_ row: Row) {
      guard let ohms = row.num("milliohms"), let warmth = row.num("celsius") else { return nil }
      at = row.when("at")
      milliohms = ohms
      celsius = warmth
      words = row.say("words")
      note = row.say("note")
      usual = row.num("usual")
      drives = row.rows("drives").suffix(HealthLimit.days).enumerated().compactMap { i, one in
        guard let at = one.when("at"), let ohms = one.num("milliohms"), let warmth = one.num("celsius") else { return nil }
        return Drive(id: i, at: at, milliohms: ohms, celsius: warmth)
      }
    }
  }
  struct Day: Equatable, Identifiable {
    /// 2026-12-01
    let id: String
    let capacity: Double?, soh: Double?, cycles: Double?, spread: Double?
  }

  private(set) var pack = Pack()
  private(set) var packAt: Date?
  private(set) var stream = Stream()
  private(set) var cells: Cells?
  private(set) var cellsAt: Date?
  private(set) var probes: Probes?
  private(set) var probesAt: Date?
  private(set) var strength: Strength?
  private(set) var controller = Controller()
  private(set) var days = [Day]()
  private(set) var trend: HealthLine?

  override func show(_ row: Row, _ has: (String) -> Bool) {
    if has("pack") {
      let next = Pack(row.obj("pack"))
      if pack != next { pack = next }
    }
    if has("packAt"), packAt != row.when("packAt") { packAt = row.when("packAt") }
    if has("stream") {
      let next = Stream(row.obj("stream"))
      if stream != next { stream = next }
    }
    if has("cells") {
      let next = row.object("cells").flatMap(Cells.init)
      if cells != next { cells = next }
    }
    if has("cellsAt"), cellsAt != row.when("cellsAt") { cellsAt = row.when("cellsAt") }
    if has("probes") {
      let next = row.object("probes").flatMap(Probes.init)
      if probes != next { probes = next }
    }
    if has("probesAt"), probesAt != row.when("probesAt") { probesAt = row.when("probesAt") }
    if has("strength") {
      let next = row.object("strength").flatMap(Strength.init)
      if strength != next { strength = next }
    }
    if has("controller") {
      let next = Controller(row.obj("controller"))
      if controller != next { controller = next }
    }
    if has("history") {
      let history = row.obj("history")
      let next: [Day] = history.named("days", HealthLimit.days) { one in
        one.words("day").map { Day(id: $0, capacity: one.num("capacity"), soh: one.num("soh"), cycles: one.num("cycles"), spread: one.num("spread")) }
      }
      if days != next { days = next }
      let line = history.object("trend").flatMap(HealthLine.init)
      if trend != line { trend = line }
    }
  }
}

@Observable final class HealthTyres: HealthPart {
  struct Wheel: Equatable, Identifiable {
    /// front_left, front_right, rear_left or rear_right
    let id: String
    let name: String
    let kpa: Double?, celsius: Double?
    let level: HealthLevel
    var bar: Double? { kpa.map { $0 / 100 } }
  }
  struct Tyres: Equatable {
    var state = HealthState.unread
    var level = HealthLevel.none
    var title = "", detail = "", source = ""
    var wheels = [Wheel]()
    init() {}
    init(_ row: Row) {
      state = row.choice("state", .unread)
      level = row.choice("level", .none)
      title = row.say("title")
      detail = row.say("detail")
      source = row.say("source")
      wheels = row.named("wheels", 8) { one in
        one.words("wheel").map {
          Wheel(id: $0, name: one.words("name") ?? $0, kpa: one.num("kpa"), celsius: one.num("celsius"), level: one.choice("level", .none))
        }
      }
    }
    func wheel(_ id: String) -> Wheel? { wheels.first { $0.id == id } }
  }
  struct Sensor: Equatable, Identifiable {
    let id: String
    let name: String
    let sensor: String?
    let heard: Bool
    let kpa: Double?, celsius: Double?
  }
  struct Sensors: Equatable {
    var state = HealthState.unread
    var at: Date?
    var rows = [Sensor]()
    init() {}
    init(_ row: Row) {
      state = row.choice("state", .unread)
      at = row.when("at")
      rows = row.named("rows", 8) { one in
        one.words("wheel").map {
          Sensor(id: $0, name: one.words("name") ?? $0, sensor: one.words("sensor"), heard: one.flag("heard"), kpa: one.num("kpa"), celsius: one.num("celsius"))
        }
      }
    }
  }
  private(set) var tyres = Tyres()
  private(set) var tyresAt: Date?
  private(set) var sensors = Sensors()

  override func show(_ row: Row, _ has: (String) -> Bool) {
    if has("tyres") {
      let next = Tyres(row.obj("tyres"))
      if tyres != next { tyres = next }
    }
    if has("tyresAt"), tyresAt != row.when("tyresAt") { tyresAt = row.when("tyresAt") }
    if has("sensors") {
      let next = Sensors(row.obj("sensors"))
      if sensors != next { sensors = next }
    }
  }
}

@Observable final class HealthEngine: HealthPart {
  struct Gauge: Equatable, Identifiable {
    let id: String
    let label: String, unit: String
    let min: Double, max: Double
    let amber: Double?
    let decimals: Int
    init?(_ row: Row) {
      guard let id = row.words("gauge"), let low = row.num("min"), let high = row.num("max"), high > low else { return nil }
      self.id = id
      label = row.words("label") ?? id
      unit = row.say("unit")
      min = low
      max = high
      amber = row.num("amber")
      decimals = Swift.min(4, row.count("decimals"))
    }
    /// Where a value stands on the scale, 0 to 1.
    func part(_ value: Double?) -> Double { value.map { Swift.min(1, Swift.max(0, ($0 - min) / (max - min))) } ?? 0 }
    func isAmber(_ value: Double?) -> Bool { value.flatMap { v in amber.map { v >= $0 } } ?? false }
  }
  struct Light: Equatable {
    let on: Bool
    let text: String
  }
  struct Test: Equatable, Identifiable {
    let id: Int
    let name: String
    let done: Bool
  }
  struct Readiness: Equatable {
    let done: Int, total: Int
    let tests: [Test]
  }
  struct Margin: Equatable, Identifiable {
    enum State: String { case outside, near, inside, notRun = "not_run" }
    let id: Int
    let name: String, test: String
    let state: State
    let value: String?, limits: String?
    /// Places on a bar from 0 to 1.
    let low: Double?, high: Double?, mark: Double?
  }
  struct Results: Equatable {
    let total: Int, outside: Int, near: Int, notRun: Int
    let tests: [Margin]
  }
  /// Information, whatever the level: its unit is inferred, so nothing here warns.
  struct Insulation: Equatable {
    enum Level: String { case unknown, good, low, veryLow = "very_low" }
    let level: Level
    let title: String, detail: String, note: String
  }
  /// Where the energy goes now. Power in kW; what is nil the car did not give.
  struct Flow: Equatable {
    enum Mode: String { case off, standing, electric, braking, generating, direct, idling, charging }
    struct Engine: Equatable { let rpm: Double?, litres: Double? }
    var state = HealthState.unread
    var mode: Mode?
    var title = "", detail = ""
    /// It gives above 0 and is charged below.
    var battery: Double?
    /// It drives above 0 and gives back below.
    var motor: Double?
    var climate: Double?, aux: Double?
    /// What the engine's generator makes, about.
    var made: Double?
    /// nil while it is stopped.
    var engine: Engine?
    var slope: Double?
    init() {}
    init(_ row: Row) {
      func kilowatts(_ key: String) -> Double? { row.num(key).flatMap { abs($0) < 2000 ? $0 : nil } }
      state = row.choice("state", .unread)
      mode = Mode(rawValue: row.str("mode"))
      title = row.say("title")
      detail = row.say("detail")
      battery = kilowatts("battery")
      motor = kilowatts("motor")
      climate = kilowatts("climate")
      aux = kilowatts("aux")
      made = kilowatts("made")
      engine = row.object("engine").map { Engine(rpm: $0.num("rpm"), litres: $0.num("litres")) }
      slope = row.num("slope")
    }

    /// Less than this is noise: nothing visibly flows.
    static let some = 0.15
    /// Which way energy moves between two parts: 1 there, -1 back, 0 not at all.
    enum Path: CaseIterable { case batteryMotor, engineBattery, engineWheels, batteryClimate, batteryAux }
    func way(_ path: Path) -> Int {
      func sign(_ value: Double?) -> Int { value.map { $0 > Self.some ? 1 : $0 < -Self.some ? -1 : 0 } ?? 0 }
      switch path {
      case .batteryMotor: return sign(motor)
      case .engineBattery: return mode == .generating || (mode == .direct && sign(battery) < 0) ? 1 : 0
      case .engineWheels: return mode == .direct ? 1 : 0
      case .batteryClimate: return max(0, sign(climate))
      case .batteryAux: return max(0, sign(aux))
      }
    }
  }
  /// The front motor and the high-voltage system.
  struct Motor: Equatable {
    var state = HealthState.unread
    /// The voltage the motor gets, and the battery's own.
    var motor: Double?, inverter: Double?, bus: Double?, pack: Double?
    /// A booster lifts the motor's voltage above the battery's: normal at speed.
    var boost = false
    /// What this car's drives have shown as usual.
    var note: String?
    var insulation: Insulation?
    var raw = [HealthLine]()
    init() {}
    init(_ row: Row) {
      state = row.choice("state", .unread)
      motor = row.num("motor")
      inverter = row.num("inverter")
      bus = row.num("bus")
      pack = row.num("pack")
      boost = row.flag("boost")
      note = row.words("note")
      insulation = row.object("insulation").flatMap { one in
        one.words("title").map { Insulation(level: one.choice("level", .unknown), title: $0, detail: one.say("detail"), note: one.say("note")) }
      }
      raw = row.named("raw", 40, HealthLine.init)
    }
  }

  private(set) var state = HealthState.unread
  private(set) var engineAt: Date?
  private(set) var gauges = [Gauge]()
  private(set) var values = [String: Double]()
  private(set) var light: Light?
  private(set) var readiness: Readiness?
  private(set) var results: Results?
  private(set) var more = [HealthLine]()
  /// What only a workshop can use.
  private(set) var raw = [HealthLine]()
  private(set) var flow = Flow()
  private(set) var motor = Motor()
  private(set) var motorAt: Date?
  /// When a new motor reading last came, by this phone's clock.
  private(set) var motorHeard: Date?
  /// A reading comes about every second; after this long without one they are no longer live.
  static let live = 12.0

  func heardMotor(_ now: Date) { motorHeard = now }

  override func show(_ row: Row, _ has: (String) -> Bool) {
    if has("state") {
      let next: HealthState = row.choice("state", .unread)
      if state != next { state = next }
    }
    if has("engineAt"), engineAt != row.when("engineAt") { engineAt = row.when("engineAt") }
    if has("gauges") {
      let next = row.named("gauges", 24, Gauge.init)
      if gauges != next { gauges = next }
    }
    if has("values") {
      let told = row.obj("values"), next = Dictionary(uniqueKeysWithValues: told.keys.prefix(100).compactMap { key in told.num(key).map { (key, $0) } })
      if values != next { values = next }
    }
    if has("light") {
      let next = row.object("light").map { Light(on: $0.flag("on"), text: $0.say("text")) }
      if light != next { light = next }
    }
    if has("readiness") {
      let next = row.object("readiness").map { one in
        Readiness(
          done: one.count("done"), total: one.count("total"),
          tests: one.rows("tests").prefix(100).enumerated().map { Test(id: $0, name: $1.say("name"), done: $1.flag("done")) })
      }
      if readiness != next { readiness = next }
    }
    if has("results") {
      let next = row.object("results").map { one in
        Results(
          total: one.count("total"), outside: one.count("outside"), near: one.count("near"), notRun: one.count("notRun"),
          tests: one.rows("tests").prefix(HealthLimit.lines).enumerated().map { Self.margin($0, $1) })
      }
      if results != next { results = next }
    }
    if has("more") {
      let next = row.named("more", HealthLimit.lines, HealthLine.init)
      if more != next { more = next }
    }
    if has("raw") {
      let next = row.named("raw", HealthLimit.lines, HealthLine.init)
      if raw != next { raw = next }
    }
    if has("flow") {
      let next = Flow(row.obj("flow"))
      if flow != next { flow = next }
    }
    if has("motor") {
      let next = Motor(row.obj("motor"))
      if motor != next { motor = next }
    }
    if has("motorAt"), motorAt != row.when("motorAt") { motorAt = row.when("motorAt") }
  }

  private static func margin(_ id: Int, _ row: Row) -> Margin {
    func place(_ key: String) -> Double? { row.num(key).map { Swift.min(1, Swift.max(0, $0)) } }
    return Margin(
      id: id, name: row.words("name") ?? "Test", test: row.say("test"), state: row.choice("state", .notRun), value: row.words("value"),
      limits: row.words("limits"), low: place("low"), high: place("high"), mark: place("mark"))
  }
}

@Observable final class HealthService: HealthPart {
  struct Service: Equatable {
    var state = HealthState.unread
    var days: Int?, km: Int?, otherKm: Int?
    var hybridKm = false, soon = false
    var text: String?
    /// nil: the car does not say.
    var warnings: Int?
    var entries = [String]()
    init() {}
    init(_ row: Row) {
      state = row.choice("state", .unread)
      days = row.whole("days")
      km = row.whole("km")
      otherKm = row.whole("otherKm")
      hybridKm = row.flag("hybridKm")
      soon = row.flag("soon")
      text = row.words("text")
      warnings = row.whole("warnings").map { Swift.max(0, $0) }
      entries = row.sayings("entries")
    }
  }
  private(set) var service = Service()
  private(set) var statusAt: Date?

  override func show(_ row: Row, _ has: (String) -> Bool) {
    let next = Service(row)
    if service != next { service = next }
    if has("statusAt"), statusAt != row.when("statusAt") { statusAt = row.when("statusAt") }
  }
}

@Observable final class HealthConsumption: HealthPart {
  struct Curve: Equatable, Identifiable {
    let id: String
    let name: String, unit: String
    let state: HealthState
    let count: Int
    /// The oldest first; nil is a gap.
    let points: [Double?]
    let average: Double?, min: Double?, max: Double?
  }
  private(set) var curves = [Curve]()
  private(set) var statusAt: Date?

  override func show(_ row: Row, _ has: (String) -> Bool) {
    if has("statusAt"), statusAt != row.when("statusAt") { statusAt = row.when("statusAt") }
    if has("curves") {
      let next: [Curve] = row.named("curves", 12) { one in
        one.words("curve").map {
          Curve(
            id: $0, name: one.words("name") ?? $0, unit: one.say("unit"), state: one.choice("state", .unread), count: one.count("count"),
            points: one.numbers("points", HealthLimit.points), average: one.num("average"), min: one.num("min"), max: one.num("max"))
        }
      }
      if curves != next { curves = next }
    }
  }
}

@Observable final class HealthHeadUnit: HealthPart {
  struct Check: Equatable, Identifiable {
    let id: String
    let name: String
    let original: String?
    let failing: Bool
  }
  struct Group: Equatable, Identifiable {
    /// power, network, camera, sound, display, sensor, usb or other
    let id: String
    let name: String
    let failing: Int
    let checks: [Check]
  }
  struct Checks: Equatable {
    var state = HealthState.unread
    var total = 0, failing = 0
    var groups = [Group]()
    init() {}
    init(_ row: Row) {
      state = row.choice("state", .unread)
      total = row.count("total")
      failing = row.count("failing")
      groups = row.named("groups", 40) { one in
        one.words("group").map { group in
          Group(
            id: group, name: one.words("name") ?? group, failing: one.count("failing"),
            checks: one.named("checks", HealthLimit.lines) { check in
              check.words("check").map { Check(id: $0, name: check.words("name") ?? $0, original: check.words("original"), failing: check.flag("failing")) }
            })
        }
      }
    }
  }
  struct Network: Equatable {
    var state = HealthState.unread
    var connected = false
    var level = HealthLevel.none
    var title = "", detail = ""
    var advice: String?
    var lines = [HealthLine]()
    init() {}
    init(_ row: Row) {
      state = row.choice("state", .unread)
      connected = row.flag("connected")
      level = row.choice("level", .none)
      title = row.say("title")
      detail = row.say("detail")
      advice = row.words("advice")
      lines = row.named("lines", HealthLimit.lines, HealthLine.init)
    }
  }
  private(set) var checks = Checks()
  private(set) var checksAt: Date?
  private(set) var network = Network()
  private(set) var networkAt: Date?

  override func show(_ row: Row, _ has: (String) -> Bool) {
    if has("checks") {
      let next = Checks(row.obj("checks"))
      if checks != next { checks = next }
    }
    if has("checksAt"), checksAt != row.when("checksAt") { checksAt = row.when("checksAt") }
    if has("network") {
      let next = Network(row.obj("network"))
      if network != next { network = next }
    }
    if has("networkAt"), networkAt != row.when("networkAt") { networkAt = row.when("networkAt") }
  }
}

// MARK: - What a unit kept with a code

struct FaultMoment: Equatable {
  struct Value: Equatable, Identifiable {
    let id: Int
    let label: String, unit: String
    let value: Double?
    let decimals: Int
  }
  enum Kind: String { case moment, nothing, raw, refused }
  let kind: Kind
  let at: Date?
  let text: String
  let values: [Value]
  let raw: String?
  let counters: String

  init(_ row: Row) {
    kind = row.choice("moment", .nothing)
    at = row.when("at")
    text = row.say("text")
    values = row.rows("values").prefix(60).enumerated().compactMap { i, one in
      one.words("label").map { Value(id: i, label: $0, unit: one.say("unit"), value: one.num("value"), decimals: Swift.min(4, one.count("decimals"))) }
    }
    raw = row.words("raw")
    counters = row.say("counters")
  }
}
