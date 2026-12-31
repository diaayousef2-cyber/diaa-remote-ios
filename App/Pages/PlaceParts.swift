import SwiftUI

extension PlaceModel.State {
  var symbol: String {
    switch self {
    case .sending: return "paperplane.fill"
    case .queued: return "clock.fill"
    case .opened(_, let guidance): return guidance ? "arrow.triangle.turn.up.right.circle.fill" : "checkmark.circle.fill"
    case .waiting(let camera): return camera ? "video.fill" : "moon.zzz.fill"
    case .notUnderstood: return "questionmark.circle.fill"
    case .noApp: return "map.fill"
    case .offline: return "wifi.slash"
    case .refused: return "exclamationmark.octagon.fill"
    }
  }
  var tint: Color {
    switch self {
    case .sending, .queued: return .dAccent
    case .opened: return .dSuccess
    case .waiting: return .dPurple
    case .notUnderstood, .noApp, .offline: return .dWarning
    case .refused: return .dDanger
    }
  }
}

/// What became of the place sent last.
struct SentPlace: View {
  let sent: PlaceModel.Sent
  var compact = false
  @Environment(Session.self) private var session

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: sent.state.symbol).font(compact ? .subheadline : .title3).foregroundStyle(sent.state.tint)
        .contentTransition(.symbolEffect(.replace)).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 1) {
        Text(sent.state.words).font((compact ? Font.caption : .subheadline).weight(.semibold)).foregroundStyle(Color.dText)
          .contentTransition(.opacity).lineLimit(compact ? 2 : 4)
        Text(sent.title + (sent.auto ? " · from your clipboard" : "")).font(compact ? .caption2 : .caption).foregroundStyle(Color.dMuted).lineLimit(1)
      }
      Spacer(minLength: 0)
      if !compact, sent.state == .notUnderstood, session.can("clipboard"), let car = session.car?.id {
        Button("Send as text") { session.companion.sendClipboard(sent.text, car: car) }.buttonStyle(PillButtonStyle())
      }
    }
    .shimmer(sent.state == .sending)
    .animation(.dSmooth, value: sent.state)
  }
}

/// While such a view is on screen it says itself what became of a place, and no message covers it.
private struct LookingAtPlaces: ViewModifier {
  @Environment(Session.self) private var session
  @State private var name = UUID().uuidString
  func body(content: Content) -> some View {
    content
      .onAppear { session.places.looking.insert(name) }
      .onDisappear { session.places.looking.remove(name) }
  }
}

extension View {
  func tellsOfPlaces() -> some View { modifier(LookingAtPlaces()) }
}

/// A page or a part of it that waits for the owner's switch in the car: one line on where it is.
struct SwitchedOff: View {
  let title: String
  let name: String
  let symbol: String

  var body: some View {
    HStack(alignment: .top, spacing: 14) {
      IconBadge(symbol: symbol, tint: .dMuted)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.headline).foregroundStyle(Color.dText)
        Text(OwnerSwitch.line(name)).font(.subheadline).foregroundStyle(Color.dMuted)
      }
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(16)
    .cardSurface()
    .accessibilityElement(children: .combine)
  }
}
