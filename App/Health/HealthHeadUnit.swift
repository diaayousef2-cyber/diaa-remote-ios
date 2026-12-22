import SwiftUI

/// The head unit's own self-checks and the car's mobile network.
struct HeadUnitPage: View {
  var body: some View {
    HealthFrame(section: .headUnit) {
      HealthColumns {
        ChecksCard()
        NetworkCard()
      }
    }
  }
}

private struct ChecksCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let part = session.health.headUnit
    let checks: HealthHeadUnit.Checks = part.checks
    let bad: Bool = checks.failing > 0
    Card {
      HealthHead(title: "Self-checks", symbol: "checklist", tint: .dPurple) { ReadAge(date: part.checksAt) }
      if checks.state == .ok {
        HStack(spacing: 16) {
          RingGauge(
            value: checks.total > 0 ? Double(checks.total - checks.failing) / Double(checks.total) : 0, tint: bad ? .dWarning : .dSuccess, lineWidth: 8
          ) {
            Text("\(checks.total - checks.failing)").font(.title3.weight(.bold)).monospacedDigit().foregroundStyle(Color.dText)
          }
          .frame(width: 72, height: 72)
          VStack(alignment: .leading, spacing: 2) {
            Text(bad ? Health.count(checks.failing, "check fails", "checks fail") : "Every check passes").font(.title3.weight(.bold))
              .foregroundStyle(Color.dText)
            Text("of \(checks.total) the head unit does by itself").font(.caption).foregroundStyle(Color.dMuted)
          }
          Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        VStack(spacing: 4) { ForEach(checks.groups) { CheckGroup(group: $0) } }
      } else {
        StateNote(state: checks.state, unread: "Not read yet. It comes by itself while the car is on.", none: "The head unit gives no self-checks.")
      }
      ReadButton(title: "Read again", what: .headUnit)
    }
  }
}

/// Folded when all of it passes.
private struct CheckGroup: View {
  let group: HealthHeadUnit.Group

  private var title: String {
    group.name + (group.failing > 0 ? ": " + Health.count(group.failing, "problem", "problems") : ", \(group.checks.count) fine")
  }

  var body: some View {
    let checks: [HealthHeadUnit.Check] = group.checks.filter(\.failing) + group.checks.filter { !$0.failing }
    HealthFold(title, open: group.failing > 0) {
      VStack(alignment: .leading, spacing: 9) {
        ForEach(checks) { check in
          HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: check.failing ? "xmark.octagon.fill" : "checkmark.circle.fill").font(.footnote)
              .foregroundStyle(check.failing ? Color.dWarning : Color.dSuccess)
              .accessibilityLabel(check.failing ? "Fails" : "Passes")
            VStack(alignment: .leading, spacing: 1) {
              Text(check.name).font(.subheadline.weight(check.failing ? .semibold : .regular)).foregroundStyle(Color.dText)
              if check.failing, let original = check.original { Text(original).font(.caption).foregroundStyle(Color.dMuted) }
            }
          }
          .accessibilityElement(children: .combine)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.bottom, 8)
    }
  }
}

private struct NetworkCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let part = session.health.headUnit
    let network: HealthHeadUnit.Network = part.network
    Card {
      HealthHead(title: "Mobile network", symbol: "antenna.radiowaves.left.and.right", tint: .dBlue) { ReadAge(date: part.networkAt) }
      if network.state == .ok {
        HStack(alignment: .top, spacing: 12) {
          Image(systemName: network.connected ? "cellularbars" : network.level.symbol).font(.title2).foregroundStyle(network.level.tint)
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 3) {
            Text(network.title).font(.headline).foregroundStyle(Color.dText)
            if !network.detail.isEmpty { Text(network.detail).font(.footnote).foregroundStyle(Color.dMuted) }
          }
        }
        .accessibilityElement(children: .combine)
        if let advice = network.advice {
          HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lightbulb.fill").foregroundStyle(Color.dAccent).accessibilityHidden(true)
            Text(advice).font(.footnote).foregroundStyle(Color.dText)
          }
          .padding(12).frame(maxWidth: .infinity, alignment: .leading)
          .cardSurface(radius: 14)
        }
        HealthLines(lines: network.lines)
      } else {
        StateNote(state: network.state, unread: "Not read yet. It comes by itself while the car is on.", none: "The car says nothing of its mobile network.")
      }
    }
  }
}
