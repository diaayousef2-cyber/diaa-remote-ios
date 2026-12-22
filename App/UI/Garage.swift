import SwiftUI
import UIKit

/// Cars and the link: what is connected and how well, saved cars, cars nearby, pairing.
struct GaragePage: View {
  var welcome: Bool = false
  @Environment(Session.self) private var session
  @Environment(\.scenePhase) private var phase
  @State private var shown = false

  private var searching: Bool {
    shown && phase == .active && !session.online && session.pairing == nil
  }
  private var fresh: [FoundCar] { session.found.filter { !$0.saved } }

  var body: some View {
    ScrollView {
      VStack(spacing: 16) {
        if let prompt = session.pairing {
          PairingView(prompt: prompt)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
        } else {
          lists.transition(.opacity)
        }
      }
      .padding(Metrics.margin)
      .frame(maxWidth: 620)
      .frame(maxWidth: .infinity)
      .animation(.dSmooth, value: session.pairing)
      .animation(.dSmooth, value: session.found)
      .animation(.dSmooth, value: session.cars)
      .animation(.dSmooth, value: session.connection)
    }
    .scrollDismissesKeyboard(.interactively)
    .pageBackground()
    .navigationTitle(session.pairing == nil ? (welcome ? "Welcome" : "Connection") : "Pair")
    .navigationBarTitleDisplayMode(welcome ? .large : .inline)
    .onAppear {
      shown = true
      session.measuring = true
    }
    .onDisappear {
      shown = false
      session.measuring = false
      session.discover(false)
    }
    .onChange(of: searching, initial: true) { _, now in session.discover(now) }
    #if DEBUG
      .onChange(of: fresh) { _, now in
        if Demo.show.hasPrefix("pair"), let car = now.first, session.pairing == nil { session.connect(car) }
      }
    #endif
  }

  @ViewBuilder private var lists: some View {
    if welcome {
      Text("Your car's controls, readings, screen and cameras. Turn on Remote in DiaaTool on the car, then pick the car here.")
        .font(.subheadline).foregroundStyle(Color.dMuted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appearStagger(0)
    }
    if session.connection != .offline { LinkCard().transition(.dArrive) }
    if let problem = session.bluetoothProblem { BluetoothHint(problem: problem).transition(.dArrive) }
    if !session.online && (welcome || fresh.isEmpty) {
      Radar().frame(height: 216).appearStagger(1)
    }
    if !fresh.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        CardTitle(title: "New cars nearby")
        ForEach(Array(fresh.enumerated()), id: \.element.id) { index, car in
          FoundCarRow(car: car).appearStagger(index).transition(.dArrive)
        }
      }
    }
    if !session.cars.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        CardTitle(title: "Your cars")
        ForEach(Array(session.cars.enumerated()), id: \.element.id) { index, car in
          SavedCarRow(car: car).appearStagger(index).transition(.dArrive)
        }
      }
    }
    if !session.online { HelpCard().appearStagger(4) }
  }
}

// MARK: - The link

private struct LinkCard: View {
  @Environment(Session.self) private var session

  var body: some View {
    let link = session.connection
    Card {
      LinkPicture(link: link)
      VStack(spacing: 4) {
        Text(session.car?.name ?? "Car").font(.title3.weight(.bold)).foregroundStyle(Color.dText)
        HStack(spacing: 7) {
          StatusDot(color: link.tint, pulsing: link.busy)
          Text(link.words).font(.subheadline).foregroundStyle(Color.dMuted).contentTransition(.opacity)
        }
      }
      .frame(maxWidth: .infinity)
      .accessibilityElement(children: .combine)
      if session.online { LinkQuality().transition(.opacity) }
      HStack {
        Label(hint, systemImage: "arrow.left.arrow.right").font(.footnote).foregroundStyle(Color.dMuted)
        Spacer(minLength: 8)
        Button(session.online ? "Disconnect" : "Cancel") { session.disconnect() }
          .buttonStyle(PillButtonStyle(tint: .dDanger))
      }
    }
  }

  private var hint: String {
    switch session.connection {
    case .online(.wifi): return "Bluetooth takes over by itself"
    case .online(.bluetooth): return "Wi-Fi takes over by itself"
    default: return "Trying Wi-Fi and Bluetooth"
    }
  }
}

/// The phone, the car, and what runs between them.
private struct LinkPicture: View {
  let link: Connection

  private var live: Bool {
    if case .online = link { return true }
    return false
  }

  var body: some View {
    HStack(spacing: 10) {
      end("iphone")
      FlowDots(active: live || link.busy, tint: link.tint, count: 4)
      Image(systemName: link.symbol)
        .font(.system(size: 18, weight: .bold))
        .foregroundStyle(link.tint)
        .contentTransition(.symbolEffect(.replace))
        .frame(width: 44, height: 44)
        .background(Circle().fill(link.tint.opacity(0.16)))
        .overlay(Circle().strokeBorder(link.tint.opacity(live ? 0.7 : 0.25), lineWidth: 1.5))
      FlowDots(active: live, tint: live ? link.tint : .dMuted, count: 4)
      end("car.fill")
    }
    .animation(.dSmooth, value: link)
    .padding(.vertical, 4)
    .accessibilityHidden(true)
  }

  private func end(_ symbol: String) -> some View {
    Image(systemName: symbol)
      .font(.system(size: 24, weight: .semibold))
      .foregroundStyle(live ? Color.dText : Color.dMuted)
      .frame(width: 58, height: 58)
      .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.dSurfaceAlt))
  }
}

private struct LinkQuality: View {
  @Environment(Session.self) private var session
  /// The last delays, only while this is on screen.
  @State private var delays: [Int] = []

  static func tint(_ ms: Int?) -> Color {
    guard let ms else { return .dMuted }
    return ms < 80 ? .dSuccess : ms < 250 ? .dWarning : .dDanger
  }

  var body: some View {
    VStack(spacing: 12) {
      // Not measured yet, or not at all: then nothing is said about it.
      if let delay = session.roundTrip {
        HStack(alignment: .bottom) {
          VStack(alignment: .leading, spacing: 1) {
            RollingText(text: "\(delay) ms", size: 24, color: Self.tint(delay))
            Text("Delay").font(.caption2).foregroundStyle(Color.dMuted)
          }
          Spacer()
          DelayBars(delays: delays)
        }
        .transition(.dArrive)
      }
      HStack(spacing: 10) {
        traffic("Received", session.bytesReceived, "arrow.down", .dBlue)
        traffic("Sent", session.bytesSent, "arrow.up", .dPurple)
      }
    }
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.dSurfaceAlt.opacity(0.6)))
    .animation(.dSmooth, value: session.roundTrip == nil)
    .onChange(of: session.bytesReceived) { _, _ in
      guard let ms = session.roundTrip else { return }
      withAnimation(.dSnappy) { delays = Array((delays + [ms]).suffix(24)) }
    }
  }

  private func traffic(_ name: String, _ bytes: Int, _ symbol: String, _ tint: Color) -> some View {
    HStack(spacing: 8) {
      Image(systemName: symbol).font(.caption.weight(.bold)).foregroundStyle(tint)
        .frame(width: 26, height: 26).background(Circle().fill(tint.opacity(0.16)))
      VStack(alignment: .leading, spacing: 0) {
        Text(Words.bytes(bytes))
          .font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(Color.dText)
          .contentTransition(.numericText())
        Text(name).font(.caption2).foregroundStyle(Color.dMuted)
      }
      Spacer(minLength: 0)
    }
    .animation(.dSmooth, value: bytes)
    .accessibilityElement(children: .combine)
  }
}

private struct DelayBars: View {
  let delays: [Int]
  var body: some View {
    let top: Double = Double(max(60, delays.max() ?? 60))
    HStack(alignment: .bottom, spacing: 3) {
      ForEach(delays.indices, id: \.self) { i in
        Capsule().fill(LinkQuality.tint(delays[i]))
          .frame(width: 4, height: max(4, 34 * Double(delays[i]) / top))
      }
    }
    .frame(height: 34, alignment: .bottom)
    .accessibilityHidden(true)
  }
}

// MARK: - Cars

private struct CarBadge: View {
  let tint: Color
  var body: some View {
    Image(systemName: "car.fill")
      .font(.system(size: 20, weight: .semibold))
      .foregroundStyle(tint)
      .frame(width: 46, height: 46)
      .background(Circle().fill(tint.opacity(0.15)))
      .accessibilityHidden(true)
  }
}

private struct FoundCarRow: View {
  let car: FoundCar
  @Environment(Session.self) private var session
  var body: some View {
    Button {
      session.connect(car)
    } label: {
      HStack(spacing: 14) {
        CarBadge(tint: car.kind == .wifi ? .dAccent : .dBlue)
        VStack(alignment: .leading, spacing: 3) {
          Text(car.name).font(.headline).foregroundStyle(Color.dText)
          Label("Found over " + car.kind.words, systemImage: car.kind.symbol)
            .font(.footnote).foregroundStyle(Color.dMuted)
        }
        Spacer(minLength: 0)
        Text("Pair").font(.subheadline.weight(.semibold)).foregroundStyle(Color.dOnAccent)
          .padding(.horizontal, 14).padding(.vertical, 8)
          .background(Capsule().fill(Color.dAccent))
      }
      .padding(14)
      .cardSurface(tint: .dAccent)
    }
    .buttonStyle(PressableStyle())
  }
}

private struct SavedCarRow: View {
  let car: Car
  @Environment(Session.self) private var session
  @State private var question: Question?

  private var mine: Bool { session.car?.id == car.id }
  private var active: Bool { mine && session.connection != .offline }
  private var near: [LinkKind] {
    var kinds: [LinkKind] = []
    for found in session.found where found.saved && (found.id == car.id || found.name == car.name) {
      if !kinds.contains(found.kind) { kinds.append(found.kind) }
    }
    return kinds
  }

  var body: some View {
    Button {
      if !active { session.connect(car) }
    } label: {
      HStack(spacing: 14) {
        CarBadge(tint: active ? session.connection.tint : .dMuted)
        VStack(alignment: .leading, spacing: 3) {
          Text(car.name).font(.headline).foregroundStyle(Color.dText)
          subtitle.font(.footnote).foregroundStyle(Color.dMuted)
        }
        Spacer(minLength: 0)
        ForEach(near, id: \.self) { kind in
          Image(systemName: kind.symbol).font(.footnote.weight(.semibold)).foregroundStyle(Color.dAccent)
            .transition(.dMorph)
        }
        Menu {
          if active {
            Button("Disconnect", systemImage: "xmark.circle") { session.disconnect() }
          } else {
            Button("Connect", systemImage: "link") { session.connect(car) }
          }
          Button("Forget this car", systemImage: "trash", role: .destructive) { ask() }
        } label: {
          Image(systemName: "ellipsis").font(.headline).foregroundStyle(Color.dMuted)
            .frame(width: 40, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("More for " + car.name)
      }
      .padding(14)
      .cardSurface(tint: active ? session.connection.tint : nil)
    }
    .buttonStyle(PressableStyle())
    .asks($question)
  }

  private func ask() {
    question = Question(
      title: "Forget \(car.name)?", message: "Pairing again needs a new code from the car.", button: "Forget"
    ) { withAnimation(.dSmooth) { session.forget(car) } }
  }

  @ViewBuilder private var subtitle: some View {
    if active {
      Text(session.connection.words)
    } else if !near.isEmpty {
      Text("In reach")
    } else if let date = car.lastConnected {
      AgeText(date: date, prefix: "Last connected ")
    } else {
      Text("Tap to connect")
    }
  }
}

// MARK: - Searching

private struct Radar: View {
  var body: some View {
    VStack(spacing: 10) {
      rings
      Text("Looking on Wi-Fi and Bluetooth").font(.footnote.weight(.medium)).foregroundStyle(Color.dMuted)
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Looking for cars on Wi-Fi and Bluetooth")
  }

  private var rings: some View {
    ZStack {
      Ambient(active: true) { time in
        Canvas { context, size in
          let center = CGPoint(x: size.width / 2, y: size.height / 2)
          let far: CGFloat = min(size.width, size.height) / 2
          for i in 0..<3 {
            let f: Double = (time / 3.2 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            let eased: Double = 1 - (1 - f) * (1 - f)
            let r: CGFloat = 34 + (far - 36) * eased
            let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            let strength: Double = sin(min(1, f * 1.15) * .pi) * 0.55
            context.stroke(ring, with: .color(Color.dAccent.opacity(strength)), lineWidth: 2)
            context.fill(ring, with: .color(Color.dAccent.opacity(strength * 0.09)))
          }
        }
      }
      Image(systemName: "car.fill").font(.system(size: 26, weight: .semibold))
        .foregroundStyle(Color.dOnAccent)
        .frame(width: 66, height: 66)
        .background(Circle().fill(Color.dAccent))
    }
  }
}

private struct BluetoothHint: View {
  let problem: String
  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.dWarning)
      Text(problem).font(.subheadline).foregroundStyle(Color.dText)
      Spacer(minLength: 0)
      Button("Settings") { openSettings() }.buttonStyle(PillButtonStyle(tint: .dWarning))
    }
    .padding(14)
    .cardSurface(tint: .dWarning)
  }
}

@MainActor private func openSettings() {
  if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
}

private struct HelpCard: View {
  @Environment(Session.self) private var session
  @State private var open = false
  @State private var address = ""

  private static let steps: [(String, String)] = [
    ("dot.radiowaves.left.and.right", "On the car, open DiaaTool → Remote and turn on the receiver."),
    ("wifi", "Join the car's hotspot, or the Wi-Fi the car is on. Bluetooth works without any network."),
    ("plus.circle", "For a first pairing, tap Pair new device on the car: it shows a six-digit code."),
    ("hand.raised", "In iPhone Settings, allow Local Network and Bluetooth for this app."),
  ]

  var body: some View {
    Card {
      Button {
        withAnimation(.dSmooth) { open.toggle() }
      } label: {
        HStack {
          Label("Can't find your car?", systemImage: "questionmark.circle.fill")
            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
          Spacer()
          Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Color.dMuted)
            .rotationEffect(.degrees(open ? 90 : 0))
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(PressableStyle(scale: 0.99))
      if open {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(Self.steps, id: \.0) { step in
            Label { Text(step.1) } icon: { Image(systemName: step.0).foregroundStyle(Color.dAccent) }
              .font(.subheadline).foregroundStyle(Color.dMuted)
          }
          Button("Open Settings") { openSettings() }.buttonStyle(PillButtonStyle())
          Divider()
          Text("Address shown on the car's Remote tab").font(.footnote).foregroundStyle(Color.dMuted)
          HStack {
            TextField("Address", text: $address)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
              .keyboardType(.numbersAndPunctuation)
              .submitLabel(.go).onSubmit(connect)
              .padding(.horizontal, 14).padding(.vertical, 10)
              .background(Capsule().fill(Color.dSurfaceAlt))
            Button("Connect", action: connect).buttonStyle(PillButtonStyle(prominent: true))
              .disabled(trimmed.isEmpty)
          }
        }
        .transition(.opacity)
      }
    }
  }

  private var trimmed: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }
  private func connect() { if !trimmed.isEmpty { session.connect(address: trimmed) } }
}

// MARK: - Pairing

private struct PairingView: View {
  let prompt: PairingPrompt
  @Environment(Session.self) private var session
  @State private var matched = false

  private var comparing: Bool { prompt.fingerprint != nil && !matched }

  var body: some View {
    VStack(spacing: 18) {
      VStack(spacing: 8) {
        Image(systemName: comparing ? "checkmark.shield.fill" : "lock.open.iphone")
          .font(.system(size: 36, weight: .medium)).foregroundStyle(Color.dAccent)
          .contentTransition(.symbolEffect(.replace))
          .frame(width: 80, height: 80)
          .background(Circle().fill(Color.dAccent.opacity(0.14)))
        Text(prompt.carName).font(.title2.weight(.bold)).foregroundStyle(Color.dText)
        Label(prompt.kind.words, systemImage: prompt.kind.symbol).font(.footnote).foregroundStyle(Color.dMuted)
      }
      if comparing, let print = prompt.fingerprint {
        FingerprintCard(fingerprint: print) {
          Haptic.success()
          if prompt.needsCode {
            withAnimation(.dSmooth) { matched = true }
          } else {
            session.trustFingerprint()
          }
        }
        .transition(.opacity)
      } else if prompt.needsCode {
        CodeCard { code in session.pair(code: code) }
        .transition(.move(edge: .trailing).combined(with: .opacity))
      }
      Button("Cancel") { session.cancelPairing() }.buttonStyle(PillButtonStyle(tint: .dMuted))
    }
    .onChange(of: prompt.fingerprint) { _, _ in matched = false }
    #if DEBUG
      .onAppear { if Demo.show == "pair:code" { matched = true } }
    #endif
  }
}

private struct FingerprintCard: View {
  let fingerprint: String
  let confirm: () -> Void

  /// "AA:BB" pieces, four in a row.
  private var pieces: [String] {
    let bytes = fingerprint.uppercased().split(separator: ":").map(String.init)
    return stride(from: 0, to: bytes.count, by: 2).map { i in
      bytes[i..<min(i + 2, bytes.count)].joined(separator: ":")
    }
  }

  private func spoken(_ all: [String]) -> String {
    let first: String = all.prefix(2).joined(separator: " ")
    let last: String = all.suffix(2).joined(separator: " ")
    return "starts with " + first + ", ends with " + last
  }

  var body: some View {
    let all = pieces
    Card {
      Text("Is this really your car?").font(.headline).foregroundStyle(Color.dText)
      Text("The car shows the same fingerprint on its Remote tab. Comparing the highlighted start and end is enough.")
        .font(.subheadline).foregroundStyle(Color.dMuted)
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
        ForEach(all.indices, id: \.self) { i in
          FingerprintPiece(text: all[i], key: i < 2 || i >= all.count - 2)
        }
      }
      .environment(\.layoutDirection, .leftToRight)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Fingerprint")
      .accessibilityValue(spoken(all))
      Button(action: confirm) { Text("It matches").frame(maxWidth: .infinity) }
        .buttonStyle(PillButtonStyle(prominent: true))
    }
  }
}

private struct FingerprintPiece: View {
  let text: String
  /// One of those worth comparing.
  let key: Bool
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    let back: Color = key ? Color.dAccent.opacity(0.15) : Color.dSurfaceAlt.opacity(0.5)
    Text(text)
      .font(.system(.footnote, design: .monospaced).weight(key ? .bold : .regular))
      .foregroundStyle(key ? Color.dAccent : Color.dMuted)
      .lineLimit(1).minimumScaleFactor(0.6)
      .frame(maxWidth: .infinity).padding(.vertical, 9)
      .background(shape.fill(back))
  }
}

private struct CodeCard: View {
  let submit: (String) -> Void
  @Environment(Session.self) private var session
  @State private var code = ""
  @State private var sent = false
  @State private var wrong = 0
  @FocusState private var focused: Bool

  var body: some View {
    Card {
      Text("Enter the code on the car").font(.headline).foregroundStyle(Color.dText)
      Text("DiaaTool → Remote → Pair new device").font(.subheadline).foregroundStyle(Color.dMuted)
      ZStack {
        TextField("", text: $code)
          .keyboardType(.numberPad)
          .textContentType(.oneTimeCode)
          .focused($focused)
          .foregroundStyle(.clear).tint(.clear)
          .accessibilityLabel("Six-digit code")
        CodeBoxes(code: code, focused: focused)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      .frame(height: 62)
      .contentShape(Rectangle())
      .onTapGesture { focused = true }
      .shake(wrong)
      .shimmer(sent)
      HStack {
        PasteButton(payloadType: String.self) { words in
          guard let first = words.first else { return }
          DispatchQueue.main.async { take(first) }
        }
        .buttonBorderShape(.capsule)
        .labelStyle(.titleAndIcon)
        Spacer()
        if sent { ProgressView() }
      }
    }
    .onAppear { focused = true }
    .onChange(of: code) { _, now in take(now) }
    .onChange(of: session.toasts.last?.id) { _, _ in
      guard sent, session.toasts.last?.kind == .error else { return }
      sent = false
      code = ""
      wrong += 1
      focused = true
    }
  }

  private func take(_ text: String) {
    let digits = String(text.filter(\.isNumber).prefix(6))
    if digits != code { code = digits }
    guard digits.count == 6, !sent else { return }
    sent = true
    Haptic.tap()
    submit(digits)
  }
}

private struct CodeBoxes: View {
  let code: String
  let focused: Bool

  var body: some View {
    let digits = Array(code)
    HStack(spacing: 8) {
      ForEach(0..<6, id: \.self) { i in
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let current: Bool = focused && i == min(digits.count, 5)
        ZStack {
          shape.fill(Color.dSurfaceAlt)
          shape.strokeBorder(current ? Color.dAccent : Color.dBorder, lineWidth: current ? 2 : 1)
          if i < digits.count {
            Text(String(digits[i])).font(.system(size: 28, weight: .bold, design: .rounded))
              .foregroundStyle(Color.dText)
              .transition(.scale(scale: 0.4).combined(with: .opacity))
          }
        }
        .frame(maxWidth: .infinity)
      }
    }
    .environment(\.layoutDirection, .leftToRight)
    .animation(.dBouncy, value: code)
    .animation(.dSnappy, value: focused)
  }
}
