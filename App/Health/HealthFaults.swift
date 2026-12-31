import SwiftUI

// Fault codes in plain words. Only an active code of a fresh read is a fault now; history is a note about
// the past and never coloured as trouble.

struct FaultsPage: View {
  /// A code to open at once, when one was tapped elsewhere.
  var first: String?
  @Environment(Session.self) private var session
  @State private var code: FaultCode?
  @State private var past: HealthFaults.Past?
  @State private var opened = false

  var body: some View {
    let health = session.health
    let report: FaultReport = health.faults.report
    HealthFrame(section: .faults) {
      HealthColumns {
        FaultSummary(report: report, fresh: health.isFresh(report.fresh, .faults))
        FaultGroups(report: report, fresh: health.isFresh(report.fresh, .faults)) { code = $0 }
        PastReads(reads: health.faults.reads, now: report.readAt) { past = $0 }
      }
    }
    .sheet(item: $code) { FaultSheet(code: $0, current: true) }
    .sheet(item: $past) { PastSheet(read: $0) }
    .onChange(of: health.known.contains(.faults), initial: true) { _, known in
      guard known, !opened else { return }
      opened = true
      if let first { code = health.faults.code(first) }
      #if DEBUG
        if Demo.show.contains("+code") { code = report.codes.first }
        if Demo.show.contains("+raw") { code = report.stories.first.flatMap { report.codes(of: $0).first } }
        if Demo.show.contains("+past") { past = health.faults.reads.last }
      #endif
    }
  }
}

/// The counts of a read, and whom it reached.
private struct FaultSummary: View {
  let report: FaultReport
  let fresh: Bool
  @Environment(Session.self) private var session

  var body: some View {
    let online: Bool = session.online
    Card {
      HealthHead(title: "Control units", symbol: "cpu.fill", tint: .dAccent) { ReadAge(date: report.readAt) }
      if report.state == .ok {
        if let counts = report.counts {
          HStack(alignment: .top, spacing: 6) {
            count(counts.active, .active, fresh ? "Now" : "Then")
            count(counts.pending, .pending, "Not confirmed")
            count(counts.stored, .stored, "Stored")
            count(counts.history, .history, "History")
          }
        }
        if let units = report.units { reached(units) }
        kind
      } else {
        StateNote(
          state: report.state,
          unread: session.health.whole || !online ? "The control units were not read yet." : "The control units were not read yet. Reading starts on the car, or here over Wi-Fi.",
          none: "The control units gave nothing.")
      }
      if session.health.whole {
        ReadButton(title: "Read fault codes", what: .faults, prominent: report.state == .unread)
        Text("About 10 seconds. It only reads.").font(.caption).foregroundStyle(Color.dMuted)
      }
    }
  }

  private func count(_ n: Int, _ state: FaultState, _ word: String) -> some View {
    let tint: Color = n > 0 ? state.tint : .dMuted
    return VStack(spacing: 4) {
      Image(systemName: state.symbol).font(.headline).foregroundStyle(tint.opacity(n > 0 ? 1 : 0.5))
      RollingText(text: "\(n)", size: 26, color: n > 0 && state != .history ? tint : .dText)
      Text(word).font(.caption2).foregroundStyle(Color.dMuted).multilineTextAlignment(.center)
        .lineLimit(2).minimumScaleFactor(0.7)
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(state == .active ? (fresh ? "Faults now" : "Faults at the last read") : word)
    .accessibilityValue("\(n)")
  }

  @ViewBuilder private func reached(_ units: FaultReport.Units) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("\(units.answered) of \(units.total) units answered · \(units.clean) without a code")
        .font(.footnote).foregroundStyle(Color.dMuted).monospacedDigit()
      if units.notAsked > 0 {
        Banner(
          text: "The read stopped early: " + Health.count(units.notAsked, "unit was", "units were") + " not asked. So this is not the whole car.",
          symbol: "exclamationmark.triangle.fill", tint: .dWarning)
      }
      if !report.silent.isEmpty {
        Label("No answer: " + report.silent.joined(separator: ", "), systemImage: FaultState.silent.symbol)
          .font(.footnote).foregroundStyle(Color.dMuted)
      } else if units.silent > 0 {
        Label(Health.count(units.silent, "unit", "units") + " did not answer", systemImage: FaultState.silent.symbol)
          .font(.footnote).foregroundStyle(Color.dMuted)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
  }

  @ViewBuilder private var kind: some View {
    if report.kind == "before_erase" { InfoNote(text: "Saved before codes were erased.", symbol: "tray.and.arrow.down.fill") }
    if report.kind == "after_erase" { InfoNote(text: "Read after codes were erased.", symbol: "eraser.fill") }
  }
}

/// Whether a picture asks for a fold to be open.
@MainActor private func unfolded(_ what: String) -> Bool {
  #if DEBUG
    return Demo.show.contains(what)
  #else
    return false
  #endif
}

extension FaultCode {
  /// How it stands to the earlier reads, when they say so.
  var history: String? {
    switch trend {
    case .first: return nil
    case .new: return "Not in the reads before"
    case .still: return since.map { "Still there since " + FaultCode.day($0) }
    case .back: return before.map { "Came back, last seen " + FaultCode.day($0) }
    }
  }
  static func day(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .shortened) }
}

extension FaultReport.Story {
  var symbol: String {
    switch id {
    case "contact": return "point.3.connected.trianglepath.dotted"
    case "restart": return "arrow.clockwise.circle"
    case "rear": return "car.rear"
    case "mobile": return "antenna.radiowaves.left.and.right.slash"
    default: return "square.stack.3d.up"
    }
  }
}

/// The codes in groups, the urgent first; those with one harmless cause as one card, the past folded away.
private struct FaultGroups: View {
  let report: FaultReport
  let fresh: Bool
  /// One of the earlier reads, not the last.
  var past = false
  let open: (FaultCode) -> Void
  @Environment(Session.self) private var session

  var body: some View {
    if report.state == .ok {
      // Cards of their own: wide pages lay them out in two columns.
      Group {
        if !report.codes.contains(where: { $0.state == .active }) && (report.counts?.active ?? 0) == 0 && report.units?.notAsked == 0 {
          Banner(
            text: fresh ? "No unit reports a fault now" : past ? "No unit reported a fault then" : "No unit reported a fault at the last read", symbol: "checkmark.seal.fill", tint: .dSuccess)
        }
        group(.active, FaultState.active.word(fresh: fresh, past: past), "")
        group(.pending, "Not confirmed yet", "Noticed on this drive or the last one. They go by themselves if they do not come back.")
        group(.stored, "Stored, not failing now", "")
        ForEach(report.stories) { StoryCard(story: $0, codes: report.codes(of: $0), open: open) }
        history
        gone
        if report.left > 0 { more }
      }
    }
  }

  @ViewBuilder private func group(_ state: FaultState, _ title: String, _ note: String) -> some View {
    let codes: [FaultCode] = report.alone(state)
    if !codes.isEmpty {
      VStack(alignment: .leading, spacing: 6) {
        CardTitle(title: title, systemImage: state.symbol, tint: state.tint)
        if !note.isEmpty { Text(note).font(.caption).foregroundStyle(Color.dMuted) }
        FaultRows(codes: codes, open: open)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(16)
      .cardSurface(tint: state == .stored || (state == .active && !fresh) ? nil : state.tint)
    }
  }

  @ViewBuilder private var history: some View {
    let codes: [FaultCode] = report.alone(.history)
    if !codes.isEmpty {
      Card {
        HealthFold(Health.count(codes.count, "note about the past", "notes about the past")) {
          InfoNote(text: "Noticed at some time since the codes were last cleared, and not now. Nothing to do.", symbol: FaultState.history.symbol)
          FaultRows(codes: codes, quiet: true, open: open)
        }
      }
    }
  }

  /// What earlier reads had and this one does not.
  @ViewBuilder private var gone: some View {
    let codes: [FaultReport.Gone] = report.gone
    if !codes.isEmpty {
      let one: Bool = codes.count == 1
      Card {
        HealthFold(Health.count(codes.count, "code", "codes") + " not seen again", open: unfolded("+gone")) {
          InfoNote(
            text: one
              ? "An earlier read had it. " + (past ? "The same unit did not report it then." : "The same unit no longer reports it.")
              : "Earlier reads had them. " + (past ? "The same units did not report them then." : "The same units no longer report them."),
            symbol: "checkmark.circle")
          LazyVStack(spacing: 0) {
            ForEach(codes) { code in
              if code.id != codes.first?.id { Divider().overlay(Color.dBorder.opacity(0.4)) }
              HealthRow(
                symbol: code.erased ? "eraser" : "checkmark.circle", tint: .dMuted, title: code.title,
                detail: code.unit + " · " + code.code + last(code), opens: false)
            }
          }
        }
      }
    }
  }

  private func last(_ code: FaultReport.Gone) -> String {
    guard let at = code.lastAt else { return code.erased ? "\nErased" : "" }
    return (code.erased ? "\nErased, last read " : "\nLast seen ") + FaultCode.day(at)
  }

  private var more: some View {
    let past: Int = min(report.left, report.counts?.history ?? 0)
    let text: String = past == report.left ? Health.count(past, "note", "notes") + " about the past" : Health.count(report.left, "more code", "more codes")
    return InfoNote(text: session.health.whole ? text + " not listed." : text + ". More over Wi-Fi.", symbol: session.health.whole ? "ellipsis.circle" : "wifi")
  }
}

/// Several codes with one harmless cause: said once, the codes on demand.
private struct StoryCard: View {
  let story: FaultReport.Story
  let codes: [FaultCode]
  let open: (FaultCode) -> Void

  var body: some View {
    Card {
      HStack(alignment: .top, spacing: 12) {
        Image(systemName: story.symbol).font(.title3.weight(.semibold)).foregroundStyle(story.state.tint).frame(width: 30)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(story.title).font(.headline).foregroundStyle(Color.dText).accessibilityAddTraits(.isHeader)
          if !story.words.isEmpty { Text(story.words).font(.caption).foregroundStyle(Color.dMuted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      if !story.cause.isEmpty { Said(label: "Likely cause", text: story.cause) }
      if !story.advice.isEmpty { Said(label: "Next step", text: story.advice) }
      if !codes.isEmpty {
        HealthFold(codes.count == 1 ? "Show the code" : "Show the \(codes.count) codes", open: unfolded("+story")) {
          FaultRows(codes: codes, quiet: true, states: true, open: open)
        }
      }
    }
  }
}

/// A sentence under a small word for what it is.
private struct Said: View {
  let label: String
  let text: String

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(label).font(.footnote.weight(.semibold)).foregroundStyle(Color.dMuted)
      Text(text).font(.subheadline).foregroundStyle(Color.dText)
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .combine)
  }
}

/// What to do about a code, beside its light bulb.
private struct NextStep: View {
  let text: String

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: "lightbulb.fill").foregroundStyle(Color.dAccent).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text("Next step").font(.footnote.weight(.semibold)).foregroundStyle(Color.dMuted)
        Text(text).font(.subheadline.weight(.medium)).foregroundStyle(Color.dText)
      }
      Spacer(minLength: 0)
    }
    .padding(14)
    .cardSurface(tint: .dAccent)
    .accessibilityElement(children: .combine)
  }
}

struct FaultRows: View {
  let codes: [FaultCode]
  /// Among codes that ask for nothing: only what changed is said.
  var quiet = false
  /// Codes of different states together: each says its own.
  var states = false
  var fresh = true
  let open: (FaultCode) -> Void

  var body: some View {
    LazyVStack(spacing: 0) {
      ForEach(codes) { code in
        if code.id != codes.first?.id { Divider().overlay(Color.dBorder.opacity(0.4)) }
        Button { open(code) } label: { row(code) }.buttonStyle(PressableStyle(scale: 0.98))
      }
    }
  }

  private func detail(_ code: FaultCode) -> String {
    let first: String = code.unit + " · " + code.code + (states ? " · " + code.state.word(fresh: fresh).lowercased() : "")
    // What the badge says already is not said again.
    guard !quiet else { return first }
    if code.trend == .back, let before = code.before { return first + "\nLast seen " + FaultCode.day(before) }
    return code.trend == .still ? first + (code.history.map { "\n" + $0 } ?? "") : first
  }

  private func row(_ code: FaultCode) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HealthRow(
        symbol: code.contact ? "point.3.connected.trianglepath.dotted" : code.state.symbol, tint: code.state.tint, title: code.title,
        detail: detail(code))
      if code.trend.badge != nil || code.lamp || code.early {
        FlowLayout(spacing: 6) {
          TrendTag(trend: code.trend)
          if code.early { EarlyTag() }
          if code.lamp { HealthTag(text: "Asks for a warning light", symbol: "light.beacon.max.fill", tint: .dWarning) }
        }
        .padding(.leading, 42).padding(.bottom, 10)
      }
    }
    .accessibilityElement(children: .combine)
  }
}

extension FaultCode.Trend {
  /// Only a change is worth a badge.
  var badge: (text: String, symbol: String)? {
    switch self {
    case .new: return ("New", "sparkle")
    case .back: return ("Came back", "arrow.uturn.backward")
    case .first, .still: return nil
    }
  }
}

private struct TrendTag: View {
  let trend: FaultCode.Trend
  var body: some View {
    if let badge = trend.badge { HealthTag(text: badge.text, symbol: badge.symbol, tint: .dAccent) }
  }
}

/// Units are still waking up then: the next read tells whether it is real.
private struct EarlyTag: View {
  var body: some View { HealthTag(text: "Just after the start", symbol: "sunrise.fill", tint: .dMuted) }
}

// MARK: - Earlier reads

private struct PastReads: View {
  let reads: [HealthFaults.Past]
  let now: Date?
  let open: (HealthFaults.Past) -> Void

  var body: some View {
    let shown: [HealthFaults.Past] = reads.filter { Words.date($0.id) != now }
    if !shown.isEmpty {
      Card {
        HealthFold(Health.count(shown.count, "earlier read", "earlier reads"), open: shown.count < 3) {
          VStack(spacing: 0) {
            ForEach(shown) { read in
              if read.id != shown.first?.id { Divider().overlay(Color.dBorder.opacity(0.4)) }
              Button { open(read) } label: {
                HealthRow(
                  symbol: read.state.symbol, tint: read.state.tint, title: Words.time(read.id),
                  detail: Health.count(read.codes, "code", "codes") + PastReads.words(read.kind))
              }
              .buttonStyle(PressableStyle(scale: 0.98))
            }
          }
        }
      }
    }
  }

  static func words(_ kind: String) -> String {
    kind == "before_erase" ? " · before erasing" : kind == "after_erase" ? " · after erasing" : ""
  }
}

private struct PastSheet: View {
  let read: HealthFaults.Past
  @Environment(Session.self) private var session
  @State private var report: FaultReport?
  @State private var problem = ""
  @State private var code: FaultCode?

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 14) {
          if let report {
            if let counts = report.counts {
              FlowLayout(spacing: 8) {
                HealthTag(text: "\(counts.active) then", symbol: FaultState.active.symbol, tint: counts.active > 0 ? .dDanger : .dMuted)
                HealthTag(text: "\(counts.pending) not confirmed", symbol: FaultState.pending.symbol, tint: counts.pending > 0 ? .dWarning : .dMuted)
                HealthTag(text: "\(counts.stored) stored", symbol: FaultState.stored.symbol, tint: counts.stored > 0 ? .dBlue : .dMuted)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
            }
            FaultGroups(report: report, fresh: false, past: true) { code = $0 }
          } else if !problem.isEmpty {
            RetryNote(message: problem) { Task { await load() } }
          } else {
            SkeletonRows(count: 4)
          }
        }
        .padding(18)
        .animation(.dSmooth, value: report == nil)
      }
      .background(Color.dBackground.ignoresSafeArea())
      .navigationTitle(Words.time(read.id))
      .navigationBarTitleDisplayMode(.inline)
      .sheet(item: $code) { FaultSheet(code: $0, current: false) }
    }
    .sheetSizes()
    .task { await load() }
  }

  private func load() async {
    problem = ""
    do {
      report = FaultReport(try await session.request("health.past", ["at": read.id]))
    } catch {
      problem = error.localizedDescription
    }
  }
}

// MARK: - One code

struct FaultSheet: View {
  let code: FaultCode
  /// Of the last read; of an earlier one nothing more is asked.
  let current: Bool
  @Environment(Session.self) private var session

  var body: some View {
    let health = session.health
    // What is known of it may grow while the sheet is open.
    let code: FaultCode = current ? health.faults.code(self.code.id) ?? self.code : self.code
    let fresh: Bool = current && health.isFresh(health.faults.report.fresh, .faults)
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        head(code, fresh)
        if !code.meaning.isEmpty { Text(code.meaning).font(.body).foregroundStyle(Color.dText) }
        if let cause = code.cause { Said(label: "Likely cause", text: cause) }
        if !code.advice.isEmpty { NextStep(text: code.advice) }
        if current && health.whole { MomentCard(code: code) }
        facts(code)
        if !code.manual.isEmpty { manual(code) }
        if !health.whole && session.online { InfoNote(text: "The likely cause, the manual's words and what the unit noticed are there over Wi-Fi.", symbol: "wifi") }
      }
      .fixedSize(horizontal: false, vertical: true)
      .padding(18)
    }
    .background(Color.dBackground.ignoresSafeArea())
    .sheetSizes()
  }

  private func head(_ code: FaultCode, _ fresh: Bool) -> some View {
    HStack(alignment: .top, spacing: 14) {
      IconBadge(symbol: code.contact ? "point.3.connected.trianglepath.dotted" : code.state.symbol, tint: code.state.tint, size: 54)
      VStack(alignment: .leading, spacing: 8) {
        Text(code.title).font(.title3.weight(.bold)).foregroundStyle(Color.dText).accessibilityAddTraits(.isHeader)
        FlowLayout(spacing: 6) {
          HealthTag(text: code.state.word(fresh: fresh, past: !current), symbol: code.state.symbol, tint: code.state.tint)
          TrendTag(trend: code.trend)
          if code.early { EarlyTag() }
          if code.lamp { HealthTag(text: "Asks for a warning light", symbol: "light.beacon.max.fill", tint: .dWarning) }
          if code.contact { HealthTag(text: "A message, not a part", symbol: "bubble.left.fill", tint: .dMuted) }
        }
      }
    }
  }

  private func facts(_ code: FaultCode) -> some View {
    Card {
      VStack(spacing: 0) {
        HealthLineRow(label: "Code", value: code.code)
        HealthLineRow(label: "Reported by", value: code.unit)
        if let failure = code.failure { HealthLineRow(label: "Kind of failure", value: failure) }
        if let history = code.history { HealthLineRow(label: "Beside earlier reads", value: history) }
        if code.seen > 1 { HealthLineRow(label: "Seen", value: "In \(code.seen) reads" + (code.firstAt.map { ", first " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "")) }
        if let status = code.status { HealthLineRow(label: "Status bits", value: Health.capital(status)) }
      }
    }
  }

  private func manual(_ code: FaultCode) -> some View {
    Card("From the manuals", systemImage: "book.closed.fill") {
      ForEach(Array(code.manual.enumerated()), id: \.offset) { _, text in
        VStack(alignment: .leading, spacing: 4) {
          Text(text.text).font(.subheadline.weight(.medium)).foregroundStyle(Color.dText)
          if let original = text.original { Text(original).font(.footnote).foregroundStyle(Color.dMuted) }
          Label(
            Health.capital(text.source) + (text.sure == "variant" ? ". It may mean something else in this car." : ""),
            systemImage: ["variant", "inferred"].contains(text.sure) ? "questionmark.circle" : "checkmark.circle"
          )
          .font(.caption).foregroundStyle(Color.dMuted)
        }
        .textSelection(.enabled)
      }
    }
  }
}

/// The instruments at the moment the unit noticed the fault.
private struct MomentCard: View {
  let code: FaultCode
  @Environment(Session.self) private var session

  var body: some View {
    let health = session.health
    let moment: HealthModel.Moment? = health.moment(code)
    Card("The moment it was noticed", systemImage: "camera.aperture", tint: .dPurple) {
      switch moment {
      case nil:
        if code.moment == "unread" {
          Text("Many units keep the instruments of that moment.").font(.subheadline).foregroundStyle(Color.dMuted)
          Button("Read it", systemImage: "arrow.clockwise") { health.readMoment(code) }
            .buttonStyle(PillButtonStyle(tint: .dPurple)).disabled(!health.ready)
          Text(health.job.asleep ? "The car is asleep." : "A few seconds.").font(.caption).foregroundStyle(Color.dMuted)
        } else {
          waiting
        }
      case .reading: waiting
      case .failed(let why): RetryNote(message: why) { health.readMoment(code) }
      case .known(let kept): told(kept)
      }
    }
    .animation(.dSmooth, value: moment)
    // Read before, it is at hand: nothing is asked of the car.
    .task(id: code.moment) { if code.moment != "unread" { health.readMoment(code) } }
    #if DEBUG
      .task { if Demo.show.contains("+read") { health.readMoment(code) } }
    #endif
  }

  private var waiting: some View {
    HStack(spacing: 10) {
      ProgressView()
      Text("Asking the unit").font(.subheadline).foregroundStyle(Color.dMuted)
    }
    .frame(minHeight: 40)
  }

  @ViewBuilder private func told(_ kept: FaultMoment) -> some View {
    Text(kept.text).font(kept.kind == .moment ? .headline : .subheadline).foregroundStyle(kept.kind == .moment ? Color.dText : Color.dMuted)
    if !kept.values.isEmpty {
      Tiles(minimum: 92, spacing: 12) {
        ForEach(kept.values) { one in
          HealthFigure(label: one.label, value: Health.number(one.value, one.decimals), unit: one.unit, size: 20)
        }
      }
    }
    if kept.kind == .moment { Text("The unit stores no time with it.").font(.caption).foregroundStyle(Color.dMuted) }
    if let raw = kept.raw {
      HealthFold("Raw values") {
        Text(Self.grouped(raw)).font(.caption.monospaced()).foregroundStyle(Color.dMuted).textSelection(.enabled)
        if !kept.counters.isEmpty && kept.counters != "none" {
          Text("Counters: " + kept.counters).font(.caption.monospaced()).foregroundStyle(Color.dMuted).textSelection(.enabled)
        }
      }
    }
  }

  /// Bytes in groups of four, so that lines can break.
  private static func grouped(_ hex: String) -> String {
    let all = Array(hex)
    return stride(from: 0, to: all.count, by: 8).map { String(all[$0..<min($0 + 8, all.count)]) }.joined(separator: " ")
  }
}
