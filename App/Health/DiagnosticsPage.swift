import SwiftUI

/// "Is my car fine?": the car's own answer, what it is about, the car by area, and a door to every part.
/// Over Bluetooth only the answer, a glance and the fault codes.
struct DiagnosticsPage: View {
  @Environment(Session.self) private var session
  @State private var open: HealthSection?
  /// The code to show first on the fault page.
  @State private var fault: String?

  var body: some View {
    let whole: Bool = session.health.whole
    HealthFrame(section: .overview, sections: [.overview, .units]) {
      HealthColumns {
        VerdictCard()
        if whole { AreasCard { open = .units } }
        IssuesCard { issue in show(issue) }
        PartsCard { section in open = section }
      }
    }
    .navigationDestination(item: $open) { section in
      switch section {
      case .faults: FaultsPage(first: fault)
      case .units: UnitsPage()
      case .battery: BatteryPage()
      case .tyres: TyresPage()
      case .engine: EnginePage()
      case .service: ServicePage()
      case .consumption: ConsumptionPage()
      case .headUnit, .overview: HeadUnitPage()
      }
    }
    .onChange(of: open) { _, now in if now == nil { fault = nil } }
    #if DEBUG
      .task { if let part = Demo.after("health") { open = HealthSection(rawValue: part) } }
    #endif
  }

  private func show(_ issue: HealthOverview.Issue) {
    guard let section = issue.section else { return }
    fault = issue.fault
    open = section
  }
}

// MARK: - The answer

extension HealthOverview.Verdict {
  var tint: Color {
    switch self {
    case .fine: return .dSuccess
    case .look: return .dWarning
    case .fault: return .dDanger
    case .unknown: return .dMuted
    }
  }
  var symbol: String {
    switch self {
    case .fine: return "checkmark.seal.fill"
    case .look: return "eye.fill"
    case .fault: return "exclamationmark.triangle.fill"
    case .unknown: return "questionmark"
    }
  }
}

private struct VerdictCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let health = session.health
    let overview = health.overview
    let level: HealthOverview.Verdict = overview.answer?.level ?? .unknown
    VStack(spacing: 16) {
      VerdictMark(level: level)
      VStack(spacing: 6) {
        Text(overview.answer?.title ?? "Not checked yet").font(.title2.weight(.bold)).foregroundStyle(Color.dText)
          .contentTransition(.opacity)
          .accessibilityAddTraits(.isHeader)
        if let detail = overview.answer?.detail, !detail.isEmpty {
          Text(detail).font(.subheadline).foregroundStyle(Color.dMuted)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      if overview.readAt != nil || overview.checkAt != nil { ages(overview) }
      if health.whole {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 10) { buttons }
          VStack(spacing: 10) { buttons }
        }
        Text("A check takes about 30 seconds, in P. It only reads.").font(.caption).foregroundStyle(Color.dMuted)
      } else if level == .unknown && overview.readAt != nil && session.online {
        InfoNote(text: "Checks start on the car, or here over Wi-Fi.", symbol: "wifi")
      }
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
    .padding(20)
    .cardSurface(tint: level == .unknown ? nil : level.tint)
    .animation(.dSmooth, value: overview.answer)
  }

  @ViewBuilder private var buttons: some View {
    ReadButton(title: "Check the car", what: .all, symbol: "stethoscope", prominent: true)
    ReadButton(title: "Codes only", what: .faults, symbol: "exclamationmark.magnifyingglass")
  }

  private func ages(_ overview: HealthOverview) -> some View {
    FlowLayoutCentered {
      if let at = overview.readAt {
        ReadAge(date: at, words: "Units read")
      }
      if let at = overview.checkAt, at != overview.readAt {
        ReadAge(date: at, words: "Full check")
      }
    }
  }
}

/// One or two short texts, side by side when they fit.
private struct FlowLayoutCentered<Content: View>: View {
  @ViewBuilder let content: () -> Content
  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 14) { content() }.fixedSize()
      VStack(spacing: 3) { content() }
    }
  }
}

/// The answer as a sign, with quiet rings around it; it bounces when it changes.
private struct VerdictMark: View {
  let level: HealthOverview.Verdict

  var body: some View {
    ZStack {
      Circle().fill(level.tint.opacity(0.10)).frame(width: 116, height: 116)
      Circle().fill(level.tint.opacity(0.16)).frame(width: 90, height: 90)
      Image(systemName: level.symbol)
        .font(.system(size: 40, weight: .semibold))
        .foregroundStyle(level.tint)
        .contentTransition(.symbolEffect(.replace))
        .symbolEffect(.bounce, value: level)
    }
    .animation(.dBouncy, value: level)
    .accessibilityHidden(true)
  }
}

// MARK: - What it is about

private struct IssuesCard: View {
  let open: (HealthOverview.Issue) -> Void
  @Environment(Session.self) private var session
  @State private var all = false

  var body: some View {
    let issues: [HealthOverview.Issue] = session.health.overview.issues
    let shown: [HealthOverview.Issue] = all || issues.count <= 5 ? issues : Array(issues.prefix(4))
    if !issues.isEmpty {
      Card("What to look at", systemImage: "eye.fill", tint: .dWarning) {
        VStack(spacing: 0) {
          ForEach(shown) { issue in
            if issue.id != shown.first?.id { Divider().overlay(Color.dBorder.opacity(0.4)) }
            row(issue)
          }
          if shown.count < issues.count {
            Button("Show \(issues.count - shown.count) more") { withAnimation(.dSmooth) { all = true } }
              .buttonStyle(PillButtonStyle()).padding(.top, 10)
          }
        }
      }
    }
  }

  /// What only Wi-Fi shows does not look like a door over Bluetooth.
  @ViewBuilder private func row(_ issue: HealthOverview.Issue) -> some View {
    let opens: Bool = issue.section.map { $0 != .overview && (session.health.whole || $0.short) } ?? false
    let picture: String = issue.fault != nil ? issue.level.symbol : issue.section?.symbol ?? issue.level.symbol
    let content = HealthRow(symbol: picture, tint: issue.level.tint, title: issue.title, detail: issue.detail, opens: opens)
    if opens {
      Button { open(issue) } label: { content }.buttonStyle(PressableStyle(scale: 0.98))
    } else {
      content
    }
  }
}

// MARK: - Every part

private struct PartsCard: View {
  let open: (HealthSection) -> Void
  @Environment(Session.self) private var session

  var body: some View {
    let health = session.health
    let glance: [HealthOverview.Glance] = health.overview.glance
    VStack(alignment: .leading, spacing: 10) {
      if health.whole {
        Tiles(minimum: 145) {
          door(.faults, "Fault codes", "What each means, and earlier reads", false)
          ForEach(glance) { one in door(one.section, one.title, one.detail, one.warn) }
          door(.consumption, "Consumption", "Electric and fuel curves", false)
        }
      } else {
        Button { open(.faults) } label: {
          HealthRow(symbol: HealthSection.faults.symbol, tint: .dDanger, title: "Fault codes", detail: "What each one means").padding(.horizontal, 14)
            .cardSurface()
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        if !glance.isEmpty {
          Tiles(minimum: 145) { ForEach(glance) { one in tile(one.section, one.title, one.detail, one.warn, false) } }
        }
      }
    }
  }

  private func door(_ section: HealthSection, _ title: String, _ detail: String, _ warn: Bool) -> some View {
    Button { open(section) } label: { tile(section, title, detail, warn, true) }.buttonStyle(PressableStyle())
  }

  private func tile(_ section: HealthSection, _ title: String, _ detail: String, _ warn: Bool, _ opens: Bool) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top) {
        IconBadge(symbol: section.symbol, tint: warn ? .dWarning : section.tint, size: 38)
        Spacer(minLength: 0)
        if warn {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.dWarning).accessibilityLabel("Worth a look")
        } else if opens {
          Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.dMuted.opacity(0.7))
            .flipsForRightToLeftLayoutDirection(true).accessibilityHidden(true)
        }
      }
      VStack(alignment: .leading, spacing: 2) {
        if title != section.title { Text(section.title).font(.caption2.weight(.semibold)).foregroundStyle(Color.dMuted) }
        Text(title).font(.subheadline.weight(.bold)).foregroundStyle(Color.dText).contentTransition(.opacity)
        Text(detail).font(.caption).foregroundStyle(Color.dMuted).contentTransition(.opacity)
      }
      .multilineTextAlignment(.leading)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .padding(14)
    .cardSurface(tint: warn ? .dWarning : nil)
    .animation(.dSmooth, value: title)
    .accessibilityElement(children: .combine)
  }
}
