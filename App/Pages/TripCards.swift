import SwiftUI

// A trip as it stands in lists, and the calendar two dates are chosen on.

/// A drive: its way drawn, where from and where to, and what it took.
struct TripCard: View {
  let trip: Trip
  /// The period's own figures: what is usual.
  let usual: TripSums?

  /// How much more or less it cost for its distance than usual, when that says something.
  private var against: Double? {
    guard let km = trip.km, km >= 2 else { return nil }
    if let mine = trip.costPer100, let all = usual?.costPer100, all > 0 { return mine / all - 1 }
    guard let mine = trip.kwhPer100, let all = usual?.kwhPer100, all > 0 else { return nil }
    return mine / all - 1
  }

  var body: some View {
    HStack(spacing: 0) {
      picture.frame(width: 100)
      VStack(alignment: .leading, spacing: 9) {
        HStack {
          Text(trip.start.formatted(date: .omitted, time: .shortened) + "  ·  " + Words.duration(trip.duration))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
          Spacer(minLength: 4)
          if let against, abs(against) >= 0.15 { difference(against) }
        }
        .font(.caption.weight(.medium)).foregroundStyle(Color.dMuted)
        TripEnds(from: trip.from, to: trip.to)
        FlowLayout(spacing: 5) {
          FactChip(text: Words.number(trip.km) + " km", symbol: "road.lanes", tint: .dAccent)
          if let kwh = trip.kwh { FactChip(text: Words.number(kwh) + " kWh", symbol: "bolt.fill", tint: .dElectric) }
          if let fuel = trip.fuel, fuel > 0 { FactChip(text: Words.number(fuel) + " L", symbol: "fuelpump.fill", tint: .dEngine) }
          if trip.cost != nil { FactChip(text: Words.money(trip.cost, trip.currency), symbol: "creditcard.fill", tint: .dPurple) }
        }
        if let part = trip.electric { ElectricBar(part: part) }
      }
      .padding(13)
    }
    .fixedSize(horizontal: false, vertical: true)
    .cardSurface()
    .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private var picture: some View {
    let tint: Color = (trip.electric ?? 1) > 0.5 ? .dElectric : .dEngine
    if OutlineShape.fits(trip.outline) {
      OutlineView(points: trip.outline, tint: tint)
    } else {
      ZStack {
        LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing)
        Image(systemName: "car.side.fill").font(.title).foregroundStyle(tint)
      }
      .accessibilityHidden(true)
    }
  }

  private func difference(_ part: Double) -> some View {
    HStack(spacing: 3) {
      Image(systemName: part < 0 ? "arrow.down.right" : "arrow.up.right").imageScale(.small)
      Text("\(Int((abs(part) * 100).rounded()))%")
    }
    .foregroundStyle(part < 0 ? Color.dSuccess : .dAmber).fontWeight(.bold)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(Int((abs(part) * 100).rounded())) percent \(part < 0 ? "less" : "more") than usual for its distance")
  }
}

struct TripEnds: View {
  let from: String
  let to: String

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      end(from.isEmpty ? "Start" : from, .dSuccess, known: !from.isEmpty)
      end(to.isEmpty ? "Finish" : to, .dDanger, known: !to.isEmpty)
    }
  }

  private func end(_ name: String, _ tint: Color, known: Bool) -> some View {
    HStack(spacing: 8) {
      Image(systemName: "mappin.circle.fill").foregroundStyle(tint).accessibilityHidden(true)
      Text(name).foregroundStyle(known ? Color.dText : Color.dMuted).lineLimit(1)
    }
    .font(.subheadline.weight(known ? .semibold : .regular))
  }
}

/// How much of the way was electric.
private struct ElectricBar: View {
  let part: Double

  var body: some View {
    GeometryReader { proxy in
      HStack(spacing: part > 0.005 && part < 0.995 ? 2 : 0) {
        if part > 0.005 { Capsule().fill(Color.dElectric).frame(width: part < 0.995 ? proxy.size.width * CGFloat(part) : proxy.size.width) }
        if part < 0.995 { Capsule().fill(Color.dEngine) }
      }
    }
    .frame(height: 5)
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(Int((part * 100).rounded())) percent electric")
  }
}

/// The same in one row.
struct TripLine: View {
  let trip: Trip

  var body: some View {
    HStack(spacing: 12) {
      if OutlineShape.fits(trip.outline) {
        OutlineView(points: trip.outline, tint: .dElectric).frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      } else {
        IconBadge(symbol: "car.side.fill", tint: .dElectric, size: 48)
      }
      VStack(alignment: .leading, spacing: 3) {
        Text(trip.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText).lineLimit(1)
        Text(trip.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()) + " · " + Words.duration(trip.duration))
          .font(.caption).monospacedDigit().foregroundStyle(Color.dMuted).lineLimit(1).minimumScaleFactor(0.8)
      }
      Spacer(minLength: 4)
      VStack(alignment: .trailing, spacing: 3) {
        Text(Words.number(trip.km) + " km").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dText)
        if trip.cost != nil { Text(Words.money(trip.cost, trip.currency)).font(.caption).monospacedDigit().foregroundStyle(Color.dMuted) }
      }
      .fixedSize()
    }
    .padding(.vertical, 8)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

struct LiveTripCard: View {
  let trip: Trip
  let open: () -> Void

  var body: some View {
    Button(action: open) {
      HStack(spacing: 14) {
        StatusDot(color: .dSuccess, pulsing: true, size: 10)
        VStack(alignment: .leading, spacing: 3) {
          Text("On the road now").font(.headline)
          Text((trip.from.isEmpty ? "Since " : "From " + trip.from + ", since ") + trip.start.formatted(date: .omitted, time: .shortened))
            .font(.caption).foregroundStyle(Color.dMuted)
        }
        Spacer()
        VStack(alignment: .trailing, spacing: 2) {
          RollingText(text: Words.number(trip.km) + " km", size: 21)
          if let kwh = trip.kwh { Text(Words.number(kwh) + " kWh").font(.caption).foregroundStyle(Color.dMuted) }
        }
        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.dMuted)
      }
      .foregroundStyle(Color.dText)
      .padding(16).cardSurface(tint: .dSuccess)
    }
    .buttonStyle(PressableStyle(scale: 0.98))
    .accessibilityElement(children: .combine)
  }
}

/// Time spent parked with the car on: a thin line between the drives.
struct ParkedLine: View {
  let trip: Trip

  var body: some View {
    HStack(spacing: 10) {
      Rectangle().fill(Color.dBorder).frame(width: 18, height: 1)
      Image(systemName: "parkingsign.circle.fill").foregroundStyle(Color.dBlue)
      Text(Words.duration(trip.duration)).monospacedDigit().foregroundStyle(Color.dText)
      if !trip.from.isEmpty { Text(trip.from).lineLimit(1) }
      if let kwh = trip.kwh, kwh >= 0.05 {
        Label(Words.number(kwh) + " kWh", systemImage: "bolt.fill").labelStyle(.titleAndIcon)
          .foregroundStyle(Color.dAmber).monospacedDigit()
      }
      Rectangle().fill(Color.dBorder).frame(maxWidth: .infinity).frame(height: 1)
    }
    .font(.caption.weight(.medium)).foregroundStyle(Color.dMuted)
    .padding(.vertical, 6)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityLabel("Parked " + Words.duration(trip.duration))
  }
}

// MARK: - Two dates

/// Any two dates: two taps on a calendar whose days carry a dot as big as what was driven, or a span at hand.
struct TripDatesSheet: View {
  let model: TripsModel
  @Environment(Session.self) private var session
  @Environment(\.dismiss) private var dismiss
  @State private var from: TripDay?
  @State private var to: TripDay?
  @State private var month: TripDay?

  private var today: TripDay { model.stats?.today ?? TripDay.of(Date()) }
  private var weekStart: Int { model.stats?.weekStart ?? 1 }

  private struct Span: Identifiable {
    let id: String
    let from: TripDay, to: TripDay
  }

  private var spans: [Span] {
    let today = today
    return [
      Span(id: "Last 7 days", from: today - 6, to: today), Span(id: "Last 30 days", from: today - 29, to: today), Span(id: "Last 90 days", from: today - 89, to: today),
      Span(id: "This month", from: today.month(), to: today), Span(id: "Last month", from: today.month(-1), to: today.month() - 1),
      Span(id: "This year", from: TripDay(today.parts.year, 1, 1), to: today),
    ]
  }

  var body: some View {
    let shown: TripDay = (month ?? to ?? today).month()
    NavigationStack {
      ScrollView {
        VStack(spacing: 16) {
          FlowLayout(spacing: 8) {
            ForEach(spans) { span in
              Chip(title: span.id, on: from == span.from && to == span.to) {
                withAnimation(.dSmooth) {
                  from = span.from
                  to = span.to
                  month = span.to.month()
                }
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          VStack(spacing: 12) {
            HStack {
              arrow("Earlier month", "chevron.left", shown.month(-1), on: shown > (model.stats?.first ?? TripDay(2000, 1, 1)).month())
              Text(shown.date.formatted(.dateTime.month(.wide).year())).font(.headline).foregroundStyle(Color.dText)
                .contentTransition(.numericText()).frame(maxWidth: .infinity)
              arrow("Later month", "chevron.right", shown.month(1), on: shown < today.month())
            }
            grid(shown)
          }
          .padding(16)
          .cardSurface()
          Text(hint).font(.subheadline.weight(.medium)).foregroundStyle(from == nil ? Color.dMuted : .dText).contentTransition(.opacity)
          Button("Show these days", systemImage: "checkmark") { done() }
            .buttonStyle(PillButtonStyle(prominent: true)).disabled(from == nil)
        }
        .padding(18)
      }
      .background(Color.dBackground.ignoresSafeArea())
      .navigationTitle("Choose dates")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
    .presentationDetents([.large])
    .environment(\.nested, false)
    .onAppear {
      if model.query.kind == .custom { (from, to) = (model.query.from, model.query.to) }
      if let stats = model.stats { month = min(stats.to, today).month() }
    }
    .task { await model.loadCalendar(session) }
  }

  private var hint: String {
    guard let from else { return "Tap the first day, then the last one." }
    guard let to else { return "From " + TripWords.day(from, today) + ". Now tap the last day." }
    let days = to.number - from.number + 1
    return TripWords.span(from, to, today: today) + (days > 1 ? " · \(days) days" : "")
  }

  private func arrow(_ title: String, _ symbol: String, _ next: TripDay, on: Bool) -> some View {
    Button(title, systemImage: symbol) { withAnimation(.dSmooth) { month = next } }
      .labelStyle(.iconOnly).buttonStyle(PillButtonStyle()).disabled(!on)
  }

  private func grid(_ month: TripDay) -> some View {
    let parts = month.parts, first = month.week(from: weekStart)
    let length = TripDay.length(parts.year, parts.month)
    let weeks: Int = (month.number - first.number + length + 6) / 7
    let top: Double = max(model.calendar.values.max() ?? 0, 1)
    return VStack(spacing: 4) {
      HStack(spacing: 0) {
        ForEach(0..<7, id: \.self) { i in
          Text((first + i).date.formatted(.dateTime.weekday(.narrow))).font(.caption2.weight(.semibold)).foregroundStyle(Color.dMuted).frame(maxWidth: .infinity)
        }
      }
      .accessibilityHidden(true)
      ForEach(0..<weeks, id: \.self) { week in
        HStack(spacing: 0) {
          ForEach(0..<7, id: \.self) { i in cell(first + (week * 7 + i), month: month, top: top) }
        }
      }
    }
    .id(month.number)
    .transition(.opacity)
  }

  @ViewBuilder private func cell(_ day: TripDay, month: TripDay, top: Double) -> some View {
    let inside: Bool = day.month() == month
    if !inside || day > today {
      Text(inside ? "\(day.parts.day)" : "").font(.subheadline).foregroundStyle(Color.dMuted.opacity(0.4)).frame(maxWidth: .infinity, minHeight: 46)
    } else {
      let edge: Bool = day == from || day == to
      let between: Bool = from.map { a in to.map { b in day >= a && day <= b } ?? false } ?? false
      let km: Double = model.calendar[day.number] ?? 0
      Button { tap(day) } label: {
        VStack(spacing: 2) {
          Text("\(day.parts.day)").font(.subheadline.weight(edge || day == today ? .bold : .regular)).monospacedDigit()
            .foregroundStyle(edge ? Color.dOnAccent : .dText)
          Circle().fill(edge ? Color.dOnAccent : .dAccent).frame(width: km > 0 ? 4 + 7 * CGFloat((km / top).squareRoot()) : 0, height: km > 0 ? 4 + 7 * CGFloat((km / top).squareRoot()) : 0)
            .frame(height: 11)
        }
        .frame(maxWidth: .infinity, minHeight: 46)
        .background {
          if edge { RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.dAccent) } else if between { Rectangle().fill(Color.dAccent.opacity(0.16)) }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(PressableStyle(haptic: false, scale: 0.92))
      .accessibilityLabel(TripWords.day(day, today))
      .accessibilityValue(km > 0 ? Words.number(km) + " kilometres" : "No drive")
      .accessibilityAddTraits(edge ? .isSelected : [])
    }
  }

  private func tap(_ day: TripDay) {
    Haptic.select()
    withAnimation(.dSnappy) {
      if let start = from, to == nil {
        (from, to) = (min(start, day), max(start, day))
      } else {
        (from, to) = (day, nil)
      }
    }
  }

  private func done() {
    guard let from else { return }
    model.choose(TripQuery(from: from, to: to ?? from), session)
    dismiss()
  }
}
