import MapKit
import SwiftUI
import UIKit

/// What a piece of text is, so that it can be shown as that.
enum ClipKind {
  case place(CLLocationCoordinate2D)
  case link(URL)
  case code(String)
  case text

  init(_ text: String) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let code = #"^[A-Z0-9][A-Z0-9 -]{2,14}[A-Z0-9]$"#
    if let at = Destination.parse(trimmed) {
      self = .place(at)
    } else if let url = URL(string: trimmed), ["https", "http"].contains(url.scheme ?? ""), url.host != nil {
      self = .link(url)
    } else if trimmed.range(of: code, options: .regularExpression) != nil,
      trimmed.contains(where: { $0.isNumber })
    {
      self = .code(trimmed)
    } else {
      self = .text
    }
  }

  var name: String {
    switch self {
    case .place: return "Place"
    case .link: return "Link"
    case .code: return "Code"
    case .text: return "Text"
    }
  }
  var symbol: String {
    switch self {
    case .place: return "mappin.and.ellipse"
    case .link: return "link"
    case .code: return "number"
    case .text: return "text.alignleft"
    }
  }
  var tint: Color {
    switch self {
    case .place: return .dDanger
    case .link: return .dBlue
    case .code: return .dPurple
    case .text: return .dAccent
    }
  }
}

struct ClipPreview: View {
  let text: String

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      switch ClipKind(text) {
      case .place(let at): map(at)
      case .link(let url): link(url)
      case .code(let code):
        Text(code).font(.system(size: 30, weight: .bold, design: .monospaced))
          .foregroundStyle(Color.dText).textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.5)
      case .text:
        Text(text).font(.subheadline).foregroundStyle(Color.dText).lineLimit(6).textSelection(.enabled)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func map(_ at: CLLocationCoordinate2D) -> some View {
    let region = MKCoordinateRegion(center: at, latitudinalMeters: 1200, longitudinalMeters: 1200)
    return Map(initialPosition: .region(region), interactionModes: []) {
      Marker("", coordinate: at).tint(Color.dDanger)
    }
    .frame(height: 130)
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .allowsHitTesting(false)
    .id(Destination.pair(at.latitude, at.longitude))
    .accessibilityHidden(true)
  }

  private func link(_ url: URL) -> some View {
    HStack(spacing: 12) {
      IconBadge(symbol: "safari.fill", tint: .dBlue)
      VStack(alignment: .leading, spacing: 2) {
        Text(url.host ?? "").font(.subheadline.weight(.semibold)).foregroundStyle(Color.dText)
        Text(url.path.isEmpty ? "/" : url.path).font(.caption).foregroundStyle(Color.dMuted)
          .lineLimit(1).truncationMode(.middle)
      }
    }
  }
}

/// Text from the car, shown as what it is, with what one does with it.
struct ReceivedClip: View {
  let text: String

  var body: some View {
    let kind = ClipKind(text)
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 6) {
        FactChip(text: kind.name, symbol: kind.symbol, tint: kind.tint)
        Spacer()
        Image(systemName: "car.side.fill")
        Image(systemName: "arrow.forward").font(.caption)
        Image(systemName: Own.symbol)
      }
      .foregroundStyle(Color.dMuted)
      .accessibilityHidden(true)
      ClipPreview(text: text)
      FlowLayout(spacing: 8) {
        Button("Copy", systemImage: "doc.on.doc") {
          UIPasteboard.general.string = text
          ClipWatch.own()
          Haptic.success()
        }
        if let url = target(kind) {
          Link(destination: url) { Label("Open", systemImage: "arrow.up.forward.app") }
        }
        ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
      }
      .buttonStyle(PillButtonStyle(tint: kind.tint))
    }
    .padding(16)
    .cardSurface(tint: kind.tint)
  }

  private func target(_ kind: ClipKind) -> URL? {
    switch kind {
    case .link(let url): return url
    case .place(let at):
      return URL(string: "https://maps.apple.com/?ll=" + Destination.pair(at.latitude, at.longitude))
    case .code, .text: return nil
    }
  }
}
