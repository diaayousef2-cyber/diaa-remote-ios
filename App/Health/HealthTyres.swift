import SwiftUI

/// Pressure and temperature at each wheel, and the sensors the car has learned.
struct TyresPage: View {
  var body: some View {
    HealthFrame(section: .tyres) {
      HealthColumns {
        WheelsCard()
        SensorsCard()
      }
    }
  }
}

private struct WheelsCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let part = session.health.tyres
    let tyres: HealthTyres.Tyres = part.tyres
    VStack(spacing: 18) {
      HStack(spacing: 14) {
        Image(systemName: tyres.state == .ok ? tyres.level.symbol : "tirepressure").font(.title.weight(.semibold))
          .foregroundStyle(tyres.state == .ok ? tyres.level.tint : .dMuted)
          .contentTransition(.symbolEffect(.replace)).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(tyres.title.isEmpty ? "Waiting for the tyres" : tyres.title).font(.title3.weight(.bold)).foregroundStyle(Color.dText)
          if !tyres.detail.isEmpty { Text(tyres.detail).font(.subheadline).foregroundStyle(Color.dMuted) }
          if part.tyresAt != nil { ReadAge(date: part.tyresAt, words: tyres.source == "sensors" ? "From the sensors" : "From the car") }
        }
        Spacer(minLength: 0)
      }
      .fixedSize(horizontal: false, vertical: true)
      if tyres.state == .none { InfoNote(text: "This car does not give its tyre pressures.", symbol: "nosign") } else { car(tyres) }
      InfoNote(text: "Sensors speak while the wheels turn: on a parked car these can be old.", symbol: "clock")
    }
    .padding(18)
    .cardSurface(tint: tyres.state == .ok && tyres.level != .none && tyres.level != .info ? tyres.level.tint : nil)
    .animation(.dSmooth, value: tyres)
  }

  private func car(_ tyres: HealthTyres.Tyres) -> some View {
    HStack(spacing: 8) {
      VStack(spacing: 46) {
        wheel(tyres.wheel("front_left"))
        wheel(tyres.wheel("rear_left"))
      }
      CarView(pose: CarPose(), muted: true, showLock: false).frame(width: 118, height: 210)
      VStack(spacing: 46) {
        wheel(tyres.wheel("front_right"))
        wheel(tyres.wheel("rear_right"))
      }
    }
    .frame(maxWidth: 440)
    .environment(\.layoutDirection, .leftToRight)
  }

  @ViewBuilder private func wheel(_ wheel: HealthTyres.Wheel?) -> some View {
    let level: HealthLevel = wheel?.level ?? .none
    let loud: Bool = level == .warn || level == .bad
    VStack(spacing: 2) {
      HStack(spacing: 4) {
        if loud { Image(systemName: level.symbol).font(.caption.weight(.bold)).foregroundStyle(level.tint) }
        RollingText(text: Health.number(wheel?.bar, 2), size: 26, color: loud ? level.tint : .dText)
      }
      Text("bar").font(.caption2).foregroundStyle(Color.dMuted)
      Text(Health.number(wheel?.kpa) + " kPa").font(.caption).monospacedDigit().foregroundStyle(Color.dMuted)
      Text(Health.number(wheel?.celsius) + " °C").font(.caption).monospacedDigit().foregroundStyle(Color.dMuted)
    }
    .lineLimit(1).minimumScaleFactor(0.6)
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(wheel?.name ?? "Wheel")
    .accessibilityValue(spoken(wheel, level))
  }

  private func spoken(_ wheel: HealthTyres.Wheel?, _ level: HealthLevel) -> String {
    guard let bar = wheel?.bar else { return "Not given" }
    let heat: String = wheel?.celsius.map { ", " + Health.number($0) + " degrees" } ?? ""
    return Health.number(bar, 2) + " bar" + heat + (level == .bad ? ", low or uneven" : level == .warn ? ", worth a look" : "")
  }
}

private struct SensorsCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let sensors: HealthTyres.Sensors = session.health.tyres.sensors
    Card {
      HealthHead(title: "Learned sensors", symbol: "sensor.tag.radiowaves.forward.fill", tint: .dBlue) {
        if sensors.at != nil { ReadAge(date: sensors.at) }
      }
      if sensors.state == .ok {
        VStack(spacing: 0) {
          ForEach(sensors.rows) { sensor in
            if sensor.id != sensors.rows.first?.id { Divider().overlay(Color.dBorder.opacity(0.4)) }
            row(sensor)
          }
        }
      } else {
        StateNote(state: sensors.state, unread: "Which sensor belongs to which wheel, and whether the car hears it.", none: "The car gave no sensors.")
      }
      ReadButton(title: sensors.state == .ok ? "Read again" : "Read the sensors", what: .tyres)
      Text("About 2 seconds, in P. Sensors are changed only on the car.").font(.caption).foregroundStyle(Color.dMuted)
    }
  }

  private func row(_ sensor: HealthTyres.Sensor) -> some View {
    HStack(spacing: 12) {
      Image(systemName: sensor.heard ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
        .foregroundStyle(sensor.heard ? Color.dSuccess : Color.dWarning).frame(width: 30).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(sensor.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
        Text(sensor.sensor == nil ? "No sensor learned" : sensor.heard ? "Heard" : "Not heard").font(.caption)
          .foregroundStyle(sensor.heard ? Color.dMuted : Color.dWarning)
      }
      Spacer(minLength: 8)
      VStack(alignment: .trailing, spacing: 2) {
        Text(sensor.sensor ?? "—").font(.footnote.monospaced().weight(.semibold)).foregroundStyle(Color.dText).textSelection(.enabled)
        Text(Health.number(sensor.kpa) + " kPa · " + Health.number(sensor.celsius) + " °C").font(.caption).monospacedDigit().foregroundStyle(Color.dMuted)
      }
    }
    .padding(.vertical, 10)
    .accessibilityElement(children: .combine)
  }
}
