import SwiftUI
import UIKit

// What the Diagnostics pages share: the frame that watches and tells of the running job, the looks of
// levels and code states, and the small parts their cards are made of.

// MARK: - Looks

extension HealthLevel {
  var tint: Color {
    switch self {
    case .good: return .dSuccess
    case .warn: return .dWarning
    case .bad: return .dDanger
    case .info, .none: return .dMuted
    }
  }
  var symbol: String {
    switch self {
    case .good: return "checkmark.circle.fill"
    case .warn: return "exclamationmark.triangle.fill"
    case .bad: return "exclamationmark.octagon.fill"
    case .info, .none: return "info.circle.fill"
    }
  }
}

extension FaultState {
  var tint: Color {
    switch self {
    case .active: return .dDanger
    case .pending: return .dWarning
    case .stored: return .dBlue
    case .fine: return .dSuccess
    case .history, .silent, .unknown: return .dMuted
    }
  }
  /// A shape of its own for each, so that nobody needs the colour.
  var symbol: String {
    switch self {
    case .active: return "exclamationmark.octagon.fill"
    case .pending: return "exclamationmark.triangle.fill"
    case .stored: return "archivebox.fill"
    case .history: return "clock.arrow.circlepath"
    case .fine: return "checkmark.circle.fill"
    case .silent: return "minus.circle.fill"
    case .unknown: return "circle.dashed"
    }
  }
  /// `past`: of an earlier read than the last.
  func word(fresh: Bool, past: Bool = false) -> String {
    switch self {
    case .active: return fresh ? "Fault now" : past ? "Fault then" : "Fault at the last read"
    case .pending: return "Not confirmed"
    case .stored: return "Stored"
    case .history: return "History"
    case .fine: return fresh ? "Fine" : "Fine at the last read"
    case .silent: return "No answer"
    case .unknown: return "Not read yet"
    }
  }
}

extension HealthSection {
  var title: String {
    switch self {
    case .overview: return "Diagnostics"
    case .faults: return "Fault codes"
    case .units: return "Control units"
    case .battery: return "Battery"
    case .tyres: return "Tyres"
    case .engine: return "Engine"
    case .service: return "Service"
    case .consumption: return "Consumption"
    case .headUnit: return "Head unit"
    }
  }
  var symbol: String {
    switch self {
    case .overview: return "stethoscope"
    case .faults: return "exclamationmark.magnifyingglass"
    case .units: return "cpu.fill"
    case .battery: return "bolt.batteryblock.fill"
    case .tyres: return "tirepressure"
    case .engine: return "engine.combustion.fill"
    case .service: return "wrench.and.screwdriver.fill"
    case .consumption: return "chart.xyaxis.line"
    case .headUnit: return "display"
    }
  }
  var tint: Color {
    switch self {
    case .overview, .faults: return .dDanger
    case .units: return .dAccent
    case .battery: return .dElectric
    case .tyres: return .dBlue
    case .engine: return .dEngine
    case .service: return .dWarning
    case .consumption: return .dElectric
    case .headUnit: return .dPurple
    }
  }
}

extension HealthModel {
  /// The car says itself whether a read still speaks of now; without a link nothing does.
  func isFresh(_ told: Bool, _ section: HealthSection) -> Bool { told && current.contains(section) }
}

// MARK: - The frame

private struct HealthWatch: ViewModifier {
  let health: HealthModel
  let sections: [HealthSection]
  @State private var page = UUID()
  /// Another page may lie over this one: only the one in front speaks and taps.
  @State private var front = false

  func body(content: Content) -> some View {
    content
      .onAppear {
        front = true
        health.show(sections, for: page)
      }
      .onDisappear {
        front = false
        health.hide(page)
      }
      .onChange(of: health.finished) { _, _ in
        guard front else { return }
        if let level = health.notice?.level, level == .warn || level == .bad { Haptic.warning() } else { Haptic.success() }
      }
      .onChange(of: health.notice) { _, notice in
        if front, let notice { UIAccessibility.post(notification: .announcement, argument: notice.text) }
      }
  }
}

/// A Diagnostics page: watches its sections while it is on screen, says when the car is away, asleep or
/// busy, and keeps the last values with their age.
struct HealthFrame<Content: View>: View {
  let section: HealthSection
  var sections: [HealthSection] = []
  @ViewBuilder let content: () -> Content
  @Environment(Session.self) private var session

  var body: some View {
    let health = session.health
    Group {
      if section.short { page(health) } else { page(health).needsWiFi(session) }
    }
    .pageBackground()
    .navigationTitle(section.title)
    .navigationBarTitleDisplayMode(.inline)
  }

  private func page(_ health: HealthModel) -> some View {
    let known: Bool = health.known.contains(section)
    return ScrollView {
      VStack(spacing: 14) {
        HealthNote(known: known)
        if known {
          content()
        } else if let problem = health.problem {
          RetryNote(message: problem) { health.again() }
        } else if session.online {
          SkeletonGrid(count: 1, height: 220)
          SkeletonRows(count: 3)
        } else {
          EmptyNote(
            session.connection.busy ? "Looking for the car" : "Not connected", systemImage: "stethoscope",
            message: "What the car says of itself appears here as soon as it is reached.")
        }
      }
      .pageColumn(1120)
      .animation(.dSmooth, value: known)
      .animation(.dSmooth, value: health.job.asleep)
      .animation(.dSmooth, value: session.online)
    }
    .refreshable { await again(health) }
    .safeAreaInset(edge: .bottom, spacing: 0) { HealthBar(section: section) }
    .modifier(HealthWatch(health: health, sections: sections.isEmpty ? [section] : sections))
  }

  private func again(_ health: HealthModel) async {
    guard session.online else { return }
    health.again()
    try? await Task.sleep(for: .milliseconds(700))
  }
}

/// Why nothing new comes, when nothing does.
private struct HealthNote: View {
  let known: Bool
  @Environment(Session.self) private var session

  var body: some View {
    if !session.online && known {
      Banner(text: "Not connected. These are the last known values.", symbol: "wifi.slash", tint: .dMuted).transition(.dArrive)
    } else if session.health.job.asleep {
      Banner(
        text: "The car is asleep. Nothing is read until it wakes, and nothing here wakes it.", symbol: "moon.zzz.fill", tint: .dPurple
      )
      .transition(.dArrive)
    } else if known, let problem = session.health.problem {
      RetryNote(message: problem) { session.health.again() }
    }
  }
}

/// What the car is reading, and how the last read ended, at hand wherever the page is scrolled to.
private struct HealthBar: View {
  let section: HealthSection
  @Environment(Session.self) private var session

  private enum Show: Equatable {
    case nothing, asking, job, followed
    case notice(HealthNotice)
  }

  private var show: Show {
    let health = session.health
    if health.job.running && health.job.following { return section == .engine || !health.whole ? .nothing : .followed }
    if health.asking != nil { return .asking }
    if health.job.running && health.telling { return .job }
    return health.notice.map(Show.notice) ?? .nothing
  }

  var body: some View {
    let now = show
    VStack(spacing: 0) {
      switch now {
      case .nothing: EmptyView()
      case .asking: bar { working(HealthJob(), "Asking the car", "") }
      case .job: bar { working(session.health.job, title(session.health.job), session.health.job.what) }
      case .followed: bar { said("The engine is being followed. Other reads wait until that ends.", "waveform.path.ecg", .dAccent, false) }
      case .notice(let notice): bar { said(notice.text, notice.level.symbol, notice.level == .info ? .dBlue : notice.level.tint, true) }
      }
    }
    .frame(maxWidth: .infinity)
    .animation(.dBouncy, value: now)
  }

  private func title(_ job: HealthJob) -> String { job.name.isEmpty ? "Reading" : job.name }

  private func bar<Inside: View>(@ViewBuilder _ inside: () -> Inside) -> some View {
    inside()
      .padding(.horizontal, 14).padding(.vertical, 10)
      .frame(maxWidth: 560, minHeight: 60)
      .glass(RoundedRectangle(cornerRadius: 24, style: .continuous))
      .shadow(color: .black.opacity(0.16), radius: 14, y: 5)
      .padding(.horizontal, Metrics.margin).padding(.bottom, 8)
      .transition(.move(edge: .bottom).combined(with: .opacity))
  }

  private func working(_ job: HealthJob, _ title: String, _ what: String) -> some View {
    HStack(spacing: 12) {
      RingGauge(value: job.part, tint: .dAccent, lineWidth: 5) {
        if job.total > 0 {
          Text("\(job.done)").font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(Color.dText)
            .contentTransition(.numericText()).minimumScaleFactor(0.6)
        } else {
          ProgressView().controlSize(.small)
        }
      }
      .frame(width: 42, height: 42)
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
        if job.total > 0 || !what.isEmpty {
          Text(what.isEmpty ? "\(job.done) of \(job.total)" : what).font(.caption).foregroundStyle(Color.dMuted)
            .contentTransition(.opacity)
        }
      }
      .lineLimit(1).minimumScaleFactor(0.8)
      Spacer(minLength: 0)
      if job.yours { Button("Stop") { session.health.cancel() }.buttonStyle(PillButtonStyle(tint: .dDanger)) }
    }
    .animation(.dSmooth, value: job)
    .accessibilityElement(children: .contain)
  }

  private func said(_ text: String, _ symbol: String, _ tint: Color, _ closes: Bool) -> some View {
    HStack(spacing: 12) {
      Image(systemName: symbol).font(.title3).foregroundStyle(tint).accessibilityHidden(true)
      Text(text).font(.subheadline.weight(.medium)).foregroundStyle(Color.dText)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      if closes {
        Button("Dismiss", systemImage: "xmark") {
          Haptic.tap()
          session.health.dismiss()
        }
        .labelStyle(.iconOnly).foregroundStyle(Color.dMuted).frame(width: 36, height: 36).contentShape(Rectangle())
      }
    }
  }
}

// MARK: - Reading

/// Asks the car to read something. Gone where the link cannot, resting while the car reads or sleeps.
struct ReadButton: View {
  let title: String
  let what: HealthModel.Read
  var symbol = "arrow.clockwise"
  var prominent = false
  @Environment(Session.self) private var session

  var body: some View {
    let health = session.health
    if health.whole {
      Button(title, systemImage: symbol) { health.read(what) }
        .buttonStyle(PillButtonStyle(prominent: prominent))
        .disabled(!health.ready)
    }
  }
}

/// "Read 5 min ago", or that it was not.
struct ReadAge: View {
  let date: Date?
  var words = "Read"
  var never = "Not read yet"

  var body: some View {
    Group {
      if let date { AgeText(date: date, prefix: words + " ") } else { Text(never) }
    }
    .font(.caption).foregroundStyle(Color.dMuted)
  }
}

/// What stands in a part without values: not read yet, or not in this car.
struct StateNote: View {
  let state: HealthState
  let unread: String
  var none = "This car does not give this."

  var body: some View {
    if state == .unread {
      InfoNote(text: unread, symbol: "circle.dashed")
    } else if state == .none {
      InfoNote(text: none, symbol: "nosign")
    }
  }
}

/// A card's title with its age and a button at its end.
struct HealthHead<End: View>: View {
  let title: String
  let symbol: String
  let tint: Color
  @ViewBuilder let end: () -> End
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
    layout {
      CardTitle(title: title, systemImage: symbol, tint: tint).fixedSize(horizontal: false, vertical: true)
      if !type.isAccessibilitySize { Spacer(minLength: 4) }
      end()
    }
  }
}

// MARK: - Parts

/// Cards side by side where there is room: each goes to the shorter column.
struct HealthColumns<Content: View>: View {
  @ViewBuilder let content: () -> Content
  @Environment(\.dynamicTypeSize) private var type
  var body: some View {
    ColumnLayout(minimum: type.isAccessibilitySize ? 460 : 340, spacing: 14) { content() }
  }
}

private struct ColumnLayout: Layout {
  let minimum: CGFloat
  let spacing: CGFloat

  private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
    let columns: Int = subviews.count < 2 ? 1 : min(2, max(1, Int((width + spacing) / (minimum + spacing))))
    let each: CGFloat = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
    var ends = [CGFloat](repeating: 0, count: columns)
    var frames: [CGRect] = []
    for view in subviews {
      let height: CGFloat = view.sizeThatFits(ProposedViewSize(width: each, height: nil)).height
      guard height > 0 else {
        frames.append(CGRect(x: 0, y: 0, width: each, height: 0))
        continue
      }
      // A little longer is still the first column: the order stays readable.
      let column: Int = columns == 1 || ends[0] <= ends[1] + 24 ? 0 : 1
      let y: CGFloat = ends[column] == 0 ? 0 : ends[column] + spacing
      frames.append(CGRect(x: (each + spacing) * CGFloat(column), y: y, width: each, height: height))
      ends[column] = y + height
    }
    return (frames, ends.max() ?? 0)
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let asked: CGFloat = proposal.width ?? minimum
    let width: CGFloat = asked.isFinite ? asked : minimum * 2 + spacing
    return CGSize(width: width, height: arrange(width, subviews).height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    for (i, frame) in arrange(bounds.width, subviews).frames.enumerated() {
      subviews[i].place(
        at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(width: frame.width, height: nil))
    }
  }
}

/// A number with its unit and what it is.
struct HealthFigure: View {
  let label: String
  let value: String
  var unit = ""
  var warn = false
  var size: CGFloat = 24

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        RollingText(text: value, size: size, color: warn ? .dWarning : .dText)
        if !unit.isEmpty { Text(unit).font(.caption.weight(.medium)).foregroundStyle(Color.dMuted).lineLimit(1) }
      }
      HStack(spacing: 4) {
        if warn { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.dWarning).accessibilityHidden(true) }
        Text(label).foregroundStyle(Color.dMuted).fixedSize(horizontal: false, vertical: true)
      }
      .font(.caption)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label)
    .accessibilityValue((value == "—" ? "Not given" : value + " " + unit) + (warn ? ", worth a look" : ""))
  }
}

/// Lines of a label and a value; a long value gets the next line.
struct HealthLines: View {
  let lines: [HealthLine]

  var body: some View {
    VStack(spacing: 0) {
      ForEach(lines) { line in
        if line.id != lines.first?.id { Divider().overlay(Color.dBorder.opacity(0.4)) }
        HealthLineRow(label: line.label, value: line.value, warn: line.warn)
      }
    }
  }
}

struct HealthLineRow: View {
  let label: String
  let value: String
  var warn = false

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        name.fixedSize()
        Spacer(minLength: 12)
        amount.fixedSize()
      }
      VStack(alignment: .leading, spacing: 3) {
        name
        amount
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.vertical, 9)
    .accessibilityElement(children: .combine)
  }

  private var name: some View {
    HStack(spacing: 5) {
      if warn { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.dWarning).accessibilityLabel("Worth a look") }
      Text(label).foregroundStyle(Color.dMuted)
    }
    .font(.subheadline)
  }
  private var amount: some View {
    Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dText).textSelection(.enabled)
  }
}

/// Something folded away until it is asked for.
struct HealthFold<Content: View>: View {
  let title: String
  @State private var open: Bool
  let content: () -> Content

  init(_ title: String, open: Bool = false, @ViewBuilder content: @escaping () -> Content) {
    self.title = title
    _open = State(initialValue: open)
    self.content = content
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Button {
        Haptic.select()
        withAnimation(.dSmooth) { open.toggle() }
      } label: {
        HStack(spacing: 8) {
          Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dAccent).multilineTextAlignment(.leading)
          Spacer(minLength: 4)
          Image(systemName: "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(Color.dAccent)
            .rotationEffect(.degrees(open ? 180 : 0)).accessibilityHidden(true)
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
      }
      .buttonStyle(PressableStyle(haptic: false, scale: 0.98))
      .accessibilityValue(open ? "Open" : "Folded")
      if open { content().transition(.opacity) }
    }
  }
}

/// A coloured shape and its word in a capsule.
struct HealthTag: View {
  let text: String
  let symbol: String
  let tint: Color

  var body: some View {
    HStack(spacing: 5) {
      Image(systemName: symbol).imageScale(.small).accessibilityHidden(true)
      Text(text).fixedSize(horizontal: false, vertical: true)
    }
    .font(.caption.weight(.semibold))
    .foregroundStyle(tint)
    .padding(.horizontal, 9).padding(.vertical, 5)
    .background(Capsule().fill(tint.opacity(0.14)))
  }
}

/// A row that opens something.
struct HealthRow: View {
  let symbol: String
  let tint: Color
  let title: String
  let detail: String
  var trailing = ""
  /// A code, in letters of one width.
  var code = true
  var opens = true

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(tint).frame(width: 30)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
        if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(Color.dMuted) }
      }
      .multilineTextAlignment(.leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      if !trailing.isEmpty { Text(trailing).font(code ? .caption.monospaced() : .subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Color.dMuted).fixedSize() }
      if opens {
        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.dMuted.opacity(0.7))
          .flipsForRightToLeftLayoutDirection(true).accessibilityHidden(true)
      }
    }
    .padding(.vertical, 10)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// Numbers the way the car writes them; a dash when it gave none.
enum Health {
  static func number(_ value: Double?, _ digits: Int = 0) -> String {
    guard let value, value.isFinite else { return "—" }
    return value.formatted(.number.precision(.fractionLength(digits)))
  }
  static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
  static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) " + (n == 1 ? one : many) }
}
