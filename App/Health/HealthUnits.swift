import SwiftUI

// The car's control units: by area on the car seen from above, and one by one.

extension HealthUnits.Area {
  var symbol: String { Self.symbol(id) }

  static func symbol(_ id: String) -> String {
    switch id {
    case "powertrain": return "engine.combustion.fill"
    case "battery": return "bolt.batteryblock.fill"
    case "chassis": return "steeringwheel"
    case "body": return "car.window.right"
    case "assist": return "dot.radiowaves.forward"
    case "cabin": return "display"
    default: return "questionmark.square.dashed"
    }
  }

  /// Where the area is on the car, front up, as parts of its picture; nil for what nobody can place.
  var place: CGPoint? {
    switch id {
    case "assist": return CGPoint(x: 0.5, y: 0.05)
    case "powertrain": return CGPoint(x: 0.5, y: 0.19)
    case "chassis": return CGPoint(x: 0.17, y: 0.24)
    case "cabin": return CGPoint(x: 0.5, y: 0.41)
    case "body": return CGPoint(x: 0.83, y: 0.53)
    case "battery": return CGPoint(x: 0.5, y: 0.66)
    default: return nil
    }
  }
}

/// The car with a mark per area, and the areas in words beside it.
struct AreasCard: View {
  var open: (() -> Void)?
  @Environment(Session.self) private var session
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let areas: [HealthUnits.Area] = session.health.units.areas
    if !areas.isEmpty {
      if let open {
        Button(action: open) { card(areas) }.buttonStyle(PressableStyle(scale: 0.985)).accessibilityHint("Shows every control unit")
      } else {
        card(areas)
      }
    }
  }

  private func card(_ areas: [HealthUnits.Area]) -> some View {
    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
    return VStack(alignment: .leading, spacing: 14) {
      HStack {
        CardTitle(title: "Control units", systemImage: "cpu.fill")
        Spacer(minLength: 4)
        if open != nil {
          Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.dMuted.opacity(0.7))
            .flipsForRightToLeftLayoutDirection(true).accessibilityHidden(true)
        }
      }
      layout {
        car(areas)
        VStack(alignment: .leading, spacing: 11) { ForEach(areas) { area in row(area) } }
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .padding(16)
    .cardSurface()
    .animation(.dSmooth, value: areas)
  }

  private func car(_ areas: [HealthUnits.Area]) -> some View {
    CarView(pose: CarPose(), muted: true, showLock: false)
      .frame(width: 142, height: 253)
      .overlay {
        GeometryReader { proxy in
          ForEach(areas) { area in
            if let place = area.place {
              mark(area).position(x: place.x * proxy.size.width, y: place.y * proxy.size.height)
            }
          }
        }
      }
      .environment(\.layoutDirection, .leftToRight)
      .accessibilityHidden(true)
  }

  private func mark(_ area: HealthUnits.Area) -> some View {
    let loud: Bool = area.state >= .stored
    return Image(systemName: area.symbol)
      .font(.system(size: 12, weight: .bold))
      .foregroundStyle(area.state.tint)
      .frame(width: 29, height: 29)
      .background(Circle().fill(Color.dSurface))
      .overlay(Circle().strokeBorder(area.state.tint, lineWidth: loud ? 2.5 : 1.5))
      .background { if loud { Circle().fill(area.state.tint.opacity(0.35)).frame(width: 41, height: 41) } }
  }

  private func row(_ area: HealthUnits.Area) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: area.state.symbol).font(.footnote.weight(.bold)).foregroundStyle(area.state.tint).frame(width: 18)
        .contentTransition(.symbolEffect(.replace))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 0) {
        Text(area.name).font(.footnote.weight(.semibold)).foregroundStyle(Color.dText)
        Text(area.words).font(.caption2).foregroundStyle(Color.dMuted)
      }
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
  }
}

// MARK: - The page

struct UnitsPage: View {
  @Environment(Session.self) private var session
  @State private var unit: HealthUnits.Unit?

  var body: some View {
    let units = session.health.units
    HealthFrame(section: .units, sections: [.units, .faults]) {
      HealthColumns {
        VStack(spacing: 14) {
          AreasCard()
          reading(units)
        }
        UnitList(units: units.units, areas: units.areas, fresh: session.health.isFresh(units.fresh, .units)) { unit = $0 }
      }
    }
    .sheet(item: $unit) { UnitSheet(unit: $0) }
    #if DEBUG
      .task {
        guard Demo.show.contains("+unit") else { return }
        try? await Task.sleep(for: .seconds(1))
        unit = units.units.max { $0.state < $1.state }
      }
    #endif
  }

  private func reading(_ units: HealthUnits) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        ReadAge(date: units.readAt)
        Spacer(minLength: 8)
        ReadButton(title: "Read codes", what: .faults)
      }
      InfoNote(text: "Reading asks every unit for its codes, as a service scanner does. It takes about 10 seconds, in P, and changes nothing.")
    }
    .padding(14)
    .cardSurface()
  }
}

private struct UnitList: View {
  let units: [HealthUnits.Unit]
  let areas: [HealthUnits.Area]
  let fresh: Bool
  let open: (HealthUnits.Unit) -> Void

  var body: some View {
    let loud: [HealthUnits.Unit] = units.filter { $0.state >= .stored || $0.state == .silent }.sorted { $0.state > $1.state }
    let calm: [HealthUnits.Unit] = units.filter { $0.state < .stored && $0.state != .silent }
    let named: [HealthUnits.Unit] = calm.filter(\.named)
    let unnamed: [HealthUnits.Unit] = calm.filter { !$0.named }
    VStack(spacing: 14) {
      if !loud.isEmpty {
        Card("With something to say", systemImage: "bubble.left.fill", tint: .dWarning) { rows(loud) }
      }
      if !named.isEmpty {
        Card(loud.isEmpty ? "All units" : "The others", systemImage: "cpu.fill") { rows(named) }
      }
      if !unnamed.isEmpty {
        Card {
          HealthFold(Health.count(unnamed.count, "unit does not say what it is", "units do not say what they are")) { rows(unnamed) }
        }
      }
    }
  }

  private func rows(_ list: [HealthUnits.Unit]) -> some View {
    VStack(spacing: 0) {
      ForEach(list) { unit in
        if unit.id != list.first?.id { Divider().overlay(Color.dBorder.opacity(0.4)) }
        Button { open(unit) } label: {
          HealthRow(
            symbol: unit.state.symbol, tint: unit.state.tint, title: unit.name,
            detail: unit.words.isEmpty ? unit.state.word(fresh: fresh) : unit.words, trailing: unit.named ? unit.id : "")
        }
        .buttonStyle(PressableStyle(scale: 0.98))
      }
    }
  }
}

private struct UnitSheet: View {
  let unit: HealthUnits.Unit
  @Environment(Session.self) private var session
  @State private var code: FaultCode?

  var body: some View {
    let health = session.health
    let codes: [FaultCode] = health.faults.report.codes.filter { $0.module == unit.id }
    let area: String = health.units.areas.first { $0.id == unit.area }?.name ?? ""
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 14) {
          IconBadge(symbol: HealthUnits.Area.symbol(unit.area), tint: unit.state.tint, size: 54)
          VStack(alignment: .leading, spacing: 5) {
            Text(unit.name).font(.title3.weight(.bold)).foregroundStyle(Color.dText)
            HealthTag(text: unit.words.isEmpty ? unit.state.word(fresh: true) : unit.words, symbol: unit.state.symbol, tint: unit.state.tint)
          }
          Spacer(minLength: 0)
        }
        if let note = unit.note { InfoNote(text: note) }
        if !unit.named { InfoNote(text: "It does not say what it is, and DiaaTool does not guess. You can name it on the car.") }
        if !codes.isEmpty {
          Card("Its codes", systemImage: "exclamationmark.magnifyingglass", tint: .dDanger) {
            FaultRows(codes: codes, states: true, fresh: health.isFresh(health.faults.report.fresh, .faults)) { code = $0 }
          }
        }
        Card {
          VStack(spacing: 0) {
            if !area.isEmpty { HealthLineRow(label: "Area", value: area) }
            HealthLineRow(label: "Address", value: "0x" + unit.id)
            if let own = unit.ownName { HealthLineRow(label: "Calls itself", value: own) }
            if let software = unit.software { HealthLineRow(label: "Software", value: software) }
            if let seen = unit.seenAt { HealthLineRow(label: "Last answer", value: seen.formatted(date: .abbreviated, time: .shortened)) }
          }
        }
      }
      .padding(18)
    }
    .background(Color.dBackground.ignoresSafeArea())
    .sheetSizes()
    .sheet(item: $code) { FaultSheet(code: $0, current: true) }
  }
}
