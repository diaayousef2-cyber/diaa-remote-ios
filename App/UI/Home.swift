import SwiftUI
import UIKit

/// Home is made of widgets: the owner chooses which, in what order and how large. Every one has the car read
/// only what it shows, only while it is on screen.
struct HomePage: View {
  @Environment(Session.self) private var session
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.accessibilityReduceMotion) private var reduce
  @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
  @State private var width: CGFloat = 0
  @State private var drag: HomeDrag?
  @State private var adding = false
  @State private var chosen: HomeWidget?
  @State private var question: Question?

  static let gap: CGFloat = 12

  private var wide: Bool { type.isAccessibilitySize }
  private var row: CGFloat { 158 * min(1.45, max(0.95, scale)) }

  var body: some View {
    let store = session.home
    let columns: Int = HomeGrid.columns(Double(width), gap: Double(Self.gap))
    let layout: HomeLayout = store.layout
    let grid: HomeGrid = layout.grid(columns: columns, wide: wide)
    ScrollView {
      VStack(spacing: 18) {
        if store.editing { EditNote().transition(.dArrive) }
        if width > 0 {
          WidgetGrid(cells: grid.cells, columns: columns, rows: grid.rows, gap: Self.gap, row: row) {
            ForEach(Array(layout.widgets.enumerated()), id: \.element.id) { i, widget in
              slot(widget, i < grid.cells.count ? grid.cells[i] : HomeCell(), columns)
            }
          }
          .transition(.opacity)
        }
        if layout.widgets.isEmpty {
          EmptyNote("Nothing on Home", systemImage: "square.grid.2x2", message: "Add widgets from every part of the app.", actionTitle: "Add a widget") { adding = true }
        }
        if !store.editing {
          Button("Edit Home", systemImage: "square.grid.2x2") { edit() }.buttonStyle(PillButtonStyle()).padding(.bottom, 8)
        }
      }
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
      .padding(Metrics.margin)
    }
    .refreshable {
      session.homeData.again()
      try? await Task.sleep(for: .milliseconds(700))
    }
    .pageBackground()
    .navigationTitle(store.editing ? "" : session.car?.name ?? "Home")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { tools(store) }
    .sheet(isPresented: $adding) { WidgetGallery { add($0) } }
    .sheet(item: $chosen) { widget in WidgetOptions(id: widget.id) }
    .asks($question)
    .onDisappear { store.save() }
    #if DEBUG
      .task {
        if Demo.show == "edit" { edit() }
        if Demo.show == "gallery" {
          edit()
          try? await Task.sleep(for: .seconds(1))
          adding = true
        }
        if Demo.show == "options" {
          edit()
          try? await Task.sleep(for: .seconds(1))
          chosen = store.layout.widgets.first { $0.kind == .controls }
        }
        // Every kind there is, each in one of its sizes.
        if let which = Demo.after("widgets") {
          let kinds = WidgetKind.allCases, half = kinds.count / 2 + 1
          let some = which.hasPrefix("a") ? kinds.prefix(half) : kinds.suffix(kinds.count - half)
          store.change { layout in
            for widget in layout.widgets { layout.remove(widget.id) }
            for kind in some {
              let sizes = kind.sizes, size = which.hasSuffix("small") ? sizes.min { $0.width * $0.height < $1.width * $1.height } : sizes.max { $0.width * $0.height < $1.width * $1.height }
              layout.add(WidgetDefaults.made(kind, size, session))
            }
          }
        }
      }
    #endif
  }

  // MARK: editing

  private func edit() {
    Haptic.success()
    withAnimation(.dSmooth) { session.home.edit() }
  }

  @ToolbarContentBuilder private func tools(_ store: HomeStore) -> some ToolbarContent {
    if store.editing {
      ToolbarItemGroup(placement: .topBarTrailing) {
        Button("Undo", systemImage: "arrow.uturn.backward") {
          Haptic.tap()
          withAnimation(.dSmooth) { store.undo() }
        }
        .disabled(!store.canUndo)
        Menu {
          Button("Back to the first layout", systemImage: "arrow.counterclockwise", role: .destructive) {
            question = Question(title: "Back to the first layout?", message: "Your widgets go. You can undo it while you edit.", button: "Reset") { withAnimation(.dSmooth) { store.reset() } }
          }
          .disabled(!store.own)
        } label: {
          Label("More", systemImage: "ellipsis.circle")
        }
        Button("Add a widget", systemImage: "plus") { adding = true }.disabled(store.layout.full)
        Button("Done") {
          Haptic.success()
          withAnimation(.dSmooth) { store.finish() }
        }
        .fontWeight(.semibold)
      }
    } else {
      ToolbarItem(placement: .topBarTrailing) { Button("Edit Home", systemImage: "square.grid.2x2") { edit() } }
    }
  }

  private func add(_ kind: WidgetKind) {
    let widget = WidgetDefaults.made(kind, nil, session)
    Haptic.success()
    withAnimation(.dSmooth) { session.home.change { $0.add(widget) } }
    session.toast(kind.title + " added at the end", .success)
    guard kind.choice != .none else { return }
    // The gallery has to be gone before the next sheet can come.
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(500))
      chosen = widget
    }
  }

  @ViewBuilder private func slot(_ widget: HomeWidget, _ cell: HomeCell, _ columns: Int) -> some View {
    let editing: Bool = session.home.editing
    let held: Bool = drag?.id == widget.id
    WidgetSlot(widget: widget, size: cell.size)
      .modifier(Jiggle(on: editing && !held && !reduce, seed: widget.id.hashValue))
      .overlay {
        if editing {
          HoldAndDrag(
            name: widget.kind.title, tapped: { chosen = widget }, began: { begin(widget, cell, columns) }, moved: { move($0, columns) }, ended: { drop() })
        }
      }
      .overlay(alignment: .topLeading) {
        if editing {
          key("minus", "Remove " + widget.kind.title, .dDanger) { withAnimation(.dSmooth) { session.home.change { $0.remove(widget.id) } } }.offset(x: -9, y: -9)
        }
      }
      .overlay(alignment: .bottomTrailing) {
        if editing && widget.kind.sizes.count > 1 {
          key("arrow.up.left.and.arrow.down.right", "Another size for " + widget.kind.title, .dAccent) { withAnimation(.dSmooth) { session.home.change { $0.resize(widget.id) } } }
            .offset(x: 7, y: 7)
        }
      }
      .scaleEffect(held ? 1.04 : 1)
      .shadow(color: .black.opacity(held ? 0.28 : 0), radius: held ? 18 : 0, y: held ? 8 : 0)
      .offset(held ? offset(cell, columns) : .zero)
      .zIndex(held ? 1 : 0)
      .transition(.scale(scale: 0.6).combined(with: .opacity))
      .accessibilityAction(named: "Move earlier") { step(widget, -1) }
      .accessibilityAction(named: "Move later") { step(widget, 1) }
  }

  private func step(_ widget: HomeWidget, _ by: Int) {
    guard session.home.editing, let at = session.home.layout.widgets.firstIndex(where: { $0.id == widget.id }) else { return }
    withAnimation(.dSmooth) { session.home.change { $0.move(widget.id, to: at + by) } }
  }

  private func key(_ symbol: String, _ title: String, _ tint: Color, _ action: @escaping () -> Void) -> some View {
    Button {
      Haptic.tap()
      action()
    } label: {
      Image(systemName: symbol).font(.system(size: 12, weight: .heavy)).foregroundStyle(.white)
        .frame(width: 28, height: 28)
        .background(Circle().fill(tint).overlay(Circle().strokeBorder(Color.dBackground, lineWidth: 2)))
        .frame(width: 40, height: 40).contentShape(Rectangle())
    }
    .buttonStyle(PressableStyle(haptic: false, scale: 0.88))
    .accessibilityLabel(title)
    .transition(.dMorph)
  }

  // MARK: dragging, in the grid's own points

  private func unit(_ columns: Int) -> CGFloat { (width - Self.gap * CGFloat(columns - 1)) / CGFloat(columns) }

  private func frame(_ cell: HomeCell, _ columns: Int) -> CGRect {
    WidgetGrid<EmptyView>.frame(cell, unit: unit(columns), gap: Self.gap, row: row)
  }

  private func begin(_ widget: HomeWidget, _ cell: HomeCell, _ columns: Int) {
    Haptic.edge()
    withAnimation(.dSnappy) { drag = HomeDrag(id: widget.id, from: frame(cell, columns), before: session.home.layout) }
  }

  private func move(_ by: CGSize, _ columns: Int) {
    guard var now = drag else { return }
    now.by = by
    drag = now
    let x: CGFloat = (now.from.midX + by.width + Self.gap / 2) / (unit(columns) + Self.gap)
    let y: CGFloat = (now.from.midY + by.height + Self.gap / 2) / (row + Self.gap)
    let layout = session.home.layout
    guard let at = layout.widgets.firstIndex(where: { $0.id == now.id }), let next = layout.nearest(now.id, x: Double(x), y: Double(y), columns: columns, wide: wide), next != at
    else { return }
    Haptic.select()
    withAnimation(.dSmooth) { session.home.slide(now.id, to: next) }
  }

  private func drop() {
    guard let last = drag else { return }
    Haptic.tap()
    session.home.dropped(from: last.before)
    withAnimation(.dBouncy) { drag = nil }
  }

  /// Under the finger, wherever its place in the grid is meanwhile.
  private func offset(_ cell: HomeCell, _ columns: Int) -> CGSize {
    guard let drag else { return .zero }
    let now = frame(cell, columns)
    return CGSize(width: drag.from.minX + drag.by.width - now.minX, height: drag.from.minY + drag.by.height - now.minY)
  }
}

private struct HomeDrag {
  let id: String
  let from: CGRect
  let before: HomeLayout
  var by = CGSize.zero
}

private struct EditNote: View {
  var body: some View {
    InfoNote(text: "Hold a widget and drag it. Tap it to choose what it shows. The arrows change its size.", symbol: "hand.draw")
      .padding(12).cardSurface(tint: .dAccent)
  }
}

/// A little life while Home is edited, each widget at its own pace.
private struct Jiggle: ViewModifier {
  let on: Bool
  let seed: Int
  @State private var swing = false

  // Always the same view, moving or not: another one would end the finger's drag on it.
  func body(content: Content) -> some View {
    let pace: Animation = .easeInOut(duration: 0.13 + Double(abs(seed % 5)) * 0.012).repeatForever(autoreverses: true)
    content
      .animation(on && swing ? pace : .easeOut(duration: 0.15)) { $0.rotationEffect(.degrees(!on ? 0 : swing ? 0.55 : -0.55)) }
      .onChange(of: on, initial: true) { _, now in swing = now }
  }
}

// MARK: - The grid

/// Widgets on their cells; a change of the cells moves them.
struct WidgetGrid<Content: View>: View {
  let cells: [HomeCell]
  let columns: Int
  let rows: Int
  let gap: CGFloat
  let row: CGFloat
  @ViewBuilder let content: Content

  var body: some View { Cells(cells: cells, columns: columns, rows: rows, gap: gap, row: row) { content } }

  static func frame(_ cell: HomeCell, unit: CGFloat, gap: CGFloat, row: CGFloat) -> CGRect {
    CGRect(
      x: CGFloat(cell.x) * (unit + gap), y: CGFloat(cell.y) * (row + gap), width: CGFloat(cell.width) * unit + CGFloat(cell.width - 1) * gap,
      height: CGFloat(cell.height) * row + CGFloat(cell.height - 1) * gap)
  }

  private struct Cells: Layout {
    let cells: [HomeCell]
    let columns: Int
    let rows: Int
    let gap: CGFloat
    let row: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
      CGSize(width: proposal.width ?? 320, height: rows > 0 ? CGFloat(rows) * row + CGFloat(rows - 1) * gap : 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
      let unit: CGFloat = max(0, (bounds.width - gap * CGFloat(columns - 1)) / CGFloat(columns))
      for (view, cell) in zip(subviews, cells) {
        let frame = WidgetGrid<EmptyView>.frame(cell, unit: unit, gap: gap, row: row)
        view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
      }
    }
  }
}

// MARK: - A finger that holds and drags

/// Held a moment, the widget comes along; moved at once, the page scrolls. Near an edge the page goes on by itself.
private struct HoldAndDrag: UIViewRepresentable {
  let name: String
  let tapped: () -> Void
  let began: () -> Void
  /// How far from where it was taken, in the page's points, however the page scrolled.
  let moved: (CGSize) -> Void
  let ended: () -> Void

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    view.backgroundColor = .clear
    let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hold(_:)))
    hold.minimumPressDuration = 0.16
    view.addGestureRecognizer(hold)
    view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap)))
    view.isAccessibilityElement = true
    view.accessibilityTraits = .button
    view.accessibilityLabel = name
    view.accessibilityHint = "Opens its options"
    view.accessibilityIdentifier = "widget " + name
    return view
  }

  func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

  static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.stop() }

  final class Coordinator: NSObject {
    var parent: HoldAndDrag
    private weak var page: UIScrollView?
    private var start = CGPoint.zero
    /// The finger on the screen.
    private var finger = CGPoint.zero
    private var link: CADisplayLink?
    init(_ parent: HoldAndDrag) { self.parent = parent }

    @objc func tap() { parent.tapped() }

    @objc func hold(_ gesture: UILongPressGestureRecognizer) {
      switch gesture.state {
      case .began:
        var above = gesture.view?.superview
        while let view = above, !(view is UIScrollView) { above = view.superview }
        page = above as? UIScrollView
        start = gesture.location(in: page)
        finger = gesture.location(in: nil)
        parent.began()
        let link = CADisplayLink(target: self, selector: #selector(roll))
        link.add(to: .main, forMode: .common)
        self.link = link
      case .changed:
        finger = gesture.location(in: nil)
        tell()
      case .ended, .cancelled, .failed:
        stop()
        parent.ended()
      default: break
      }
    }

    func stop() {
      link?.invalidate()
      link = nil
    }

    private func tell() {
      guard let page else { return }
      let now = page.convert(finger, from: nil)
      parent.moved(CGSize(width: now.x - start.x, height: now.y - start.y))
    }

    @objc private func roll(_ link: CADisplayLink) {
      guard let page, let window = page.window else { return }
      let shown = page.convert(page.bounds, to: window), inset = page.adjustedContentInset, edge: CGFloat = 80
      let above = finger.y - (shown.minY + inset.top), below = shown.maxY - inset.bottom - finger.y
      let speed: CGFloat = above < edge ? -(edge - above) / edge : below < edge ? (edge - below) / edge : 0
      guard speed != 0 else { return }
      let least = -inset.top, most = max(least, page.contentSize.height + inset.bottom - page.bounds.height)
      let next = min(most, max(least, page.contentOffset.y + min(1, max(-1, speed)) * 620 * CGFloat(link.targetTimestamp - link.timestamp)))
      guard next != page.contentOffset.y else { return }
      page.contentOffset.y = next
      tell()
    }
  }
}

// MARK: - One widget

/// A widget in its place. Far from the screen it is only its shape: nothing is read for it.
private struct WidgetSlot: View {
  let widget: HomeWidget
  let size: WidgetSize
  @State private var near = false

  var body: some View {
    ZStack {
      if near {
        WidgetView(widget: widget, size: size).transition(.opacity)
      } else {
        RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).fill(Color.dSurface)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onGeometryChange(for: Bool.self) { proxy in
      guard let page = proxy.bounds(of: .scrollView) else { return true }
      let own = CGRect(origin: .zero, size: proxy.size)
      return page.insetBy(dx: 0, dy: -140).intersects(own)
    } action: { near = $0 }
  }
}
