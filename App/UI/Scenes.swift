import SwiftUI

struct ScenesPage: View {
  @Environment(Session.self) private var session
  @State private var editing: Scene?
  @State private var question: Question?

  var body: some View {
    let store = session.scenes
    List {
      if store.scenes.isEmpty {
        EmptyNote(
          "One tap, many things", systemImage: "sparkles",
          message: "A scene sets several controls in order: cool the car, close the windows, lock the doors.",
          actionTitle: "New scene", action: { editing = Scene.blank })
          .listRowBackground(Color.clear).listRowSeparator(.hidden)
      }
      ForEach(store.scenes) { scene in
        SceneRow(scene: scene) { editing = scene }
          .listRowBackground(Color.clear).listRowSeparator(.hidden)
          .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
          .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash") { ask(scene) }.tint(Color.dDanger)
            Button("Edit", systemImage: "pencil") { editing = scene }.tint(Color.dBlue)
          }
      }
      .onMove { from, to in store.move(from: from, to: to) }
      if store.scenes.count > 1 {
        InfoNote(text: "Hold a scene and drag it to change the order.", symbol: "arrow.up.arrow.down")
          .listRowBackground(Color.clear).listRowSeparator(.hidden)
      }
    }
    .listStyle(.plain)
    .listSurface()
    .asks($question)
    .navigationTitle("Scenes")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button("New scene", systemImage: "plus") { editing = Scene.blank }
      }
    }
    .sheet(item: $editing) { scene in SceneEditor(scene: scene) }
    #if DEBUG
      .task {
        guard Demo.show == "editor" else { return }
        try? await Task.sleep(for: .seconds(1))
        editing = store.scenes.dropFirst().first
      }
    #endif
  }
}

extension ScenesPage {
  private func ask(_ scene: Scene) {
    question = Question(
      title: "Delete \(scene.name)?", message: "Only the scene goes; the car is not touched.", button: "Delete"
    ) { withAnimation(.dSmooth) { session.scenes.remove(scene) } }
  }
}

extension Scene {
  static var blank: Scene { Scene(id: UUID(), name: "", symbol: "sparkles", color: 0x3FC8AA, steps: []) }
}

extension SceneStep {
  /// The control as it is now, or its next state when it is a switch that is off.
  static func make(_ item: PanelItem) -> SceneStep {
    if item.kind == .button {
      let on: Int? = item.states.firstIndex { $0.lit }
      return SceneStep(control: item.id, name: item.name, state: on ?? item.state, value: nil)
    }
    return SceneStep(control: item.id, name: item.name, state: nil, value: item.value ?? item.min)
  }
}

/// Runs a scene with its progress around the symbol.
struct SceneButton: View {
  let scene: Scene
  var size: CGFloat = 50
  @Environment(Session.self) private var session

  var body: some View {
    let store = session.scenes
    let running: Bool = store.running == scene.id
    let tint = Color.item(scene.color)
    let part: Double = running ? Double(store.progress) / Double(max(1, scene.steps.count)) : 0
    ZStack {
      Circle().fill(running ? tint.opacity(0.2) : tint)
      Image(systemName: scene.symbol).font(.system(size: size * 0.4, weight: .semibold))
        .foregroundStyle(running ? tint : Color.dSurface)
        .symbolEffect(.pulse, options: .repeating, isActive: running)
      if running {
        Circle().stroke(tint.opacity(0.2), lineWidth: 4)
        Circle().trim(from: 0, to: max(0.03, part))
          .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
          .rotationEffect(.degrees(-90))
          .animation(.dSmooth, value: part)
      }
    }
    .frame(width: size, height: size)
    .animation(.dBouncy, value: running)
  }
}

@MainActor
func runScene(_ scene: Scene, _ session: Session) {
  guard session.scenes.running == nil else { return }
  guard session.online else {
    session.toast("Connect to the car first", .warning)
    return
  }
  Haptic.tap()
  Task { await session.scenes.run(scene) }
}

private struct SceneRow: View {
  let scene: Scene
  let edit: () -> Void
  @Environment(Session.self) private var session

  var body: some View {
    let store = session.scenes
    let running: Bool = store.running == scene.id
    HStack(spacing: 14) {
      Button {
        runScene(scene, session)
      } label: {
        HStack(spacing: 14) {
          SceneButton(scene: scene)
          VStack(alignment: .leading, spacing: 3) {
            Text(scene.name).font(.headline).foregroundStyle(Color.dText)
            if running || scene.steps.isEmpty {
              Text(running ? progress(store.progress) : "No steps yet")
                .font(.footnote).foregroundStyle(Color.dMuted).lineLimit(1)
                .contentTransition(.numericText()).frame(minHeight: 26)
            } else {
              steps
            }
          }
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(PressableStyle())
      .accessibilityLabel("Run " + scene.name)
      .accessibilityValue(scene.steps.map(\.name).joined(separator: ", "))
      Button(action: edit) {
        Image(systemName: "slider.horizontal.3").foregroundStyle(Color.dMuted)
          .frame(width: 40, height: 44).contentShape(Rectangle())
      }
      .buttonStyle(PressableStyle())
      .accessibilityLabel("Edit " + scene.name)
    }
    .padding(14)
    .cardSurface(tint: running ? .item(scene.color) : nil)
    .animation(.dSmooth, value: running)
  }

  /// What it sets, as the car's own icons, with the value where there is one.
  private var steps: some View {
    HStack(spacing: 5) {
      ForEach(scene.steps.prefix(5)) { step in
        let item: PanelItem? = session.controls.item(for: step)
        let state: ItemState? = step.state.flatMap { i in item.flatMap { $0.states.indices.contains(i) ? $0.states[i] : nil } }
        HStack(spacing: 4) {
          GlyphView(panel: session.controls, key: state?.icon ?? item?.icon ?? "", tint: item == nil ? .dMuted : .item(scene.color), size: 15)
          if let item, let value = step.value {
            Text(item.text(for: value)).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Color.dText)
          }
        }
        .padding(.horizontal, 6).frame(height: 26)
        .background(Capsule().fill(Color.item(scene.color).opacity(0.14)))
      }
      if scene.steps.count > 5 {
        Text("+\(scene.steps.count - 5)").font(.caption.weight(.semibold)).foregroundStyle(Color.dMuted)
      }
    }
    .lineLimit(1)
  }

  private func progress(_ at: Int) -> String {
    let name: String = scene.steps.indices.contains(at) ? scene.steps[at].name : ""
    return "Step \(min(at + 1, scene.steps.count)) of \(scene.steps.count)  " + name
  }
}

// MARK: - Editor

private struct SceneEditor: View {
  @State var scene: Scene
  @Environment(Session.self) private var session
  @Environment(\.dismiss) private var dismiss
  @State private var adding = false

  private static let symbols = [
    "sparkles", "snowflake", "flame.fill", "sun.max.fill", "moon.stars.fill", "wind", "lock.fill",
    "lock.open.fill", "car.fill", "bolt.fill", "music.note", "speaker.slash.fill", "leaf.fill", "bed.double.fill",
    "house.fill", "briefcase.fill", "figure.walk", "cloud.rain.fill", "star.fill", "heart.fill",
  ]
  private static let colors = [
    0x3FC8AA, 0x4EA0E6, 0xB592F2, 0xEA7271, 0xEFB34C, 0x5CC877, 0xFF8A2B, 0x7FC8F8,
  ]

  private var ready: Bool {
    !scene.steps.isEmpty && !scene.name.trimmingCharacters(in: .whitespaces).isEmpty
  }

  var body: some View {
    let panel = session.controls
    NavigationStack {
      List {
        Section {
          HStack(spacing: 14) {
            SceneButton(scene: scene)
            TextField("Name", text: $scene.name).font(.title3.weight(.semibold))
          }
          symbolPicker
          colorPicker
        }
        .listRowBackground(Color.dSurface)
        Section {
          ForEach($scene.steps) { $step in
            StepRow(step: $step, item: panel.item(for: step), panel: panel)
          }
          .onMove { scene.steps.move(fromOffsets: $0, toOffset: $1) }
          .onDelete { scene.steps.remove(atOffsets: $0) }
          Button("Add a control", systemImage: "plus") { adding = true }
        } header: {
          Text("Steps")
        } footer: {
          Text("They run in this order, each after the car has finished the one before. A failure stops the scene.")
        }
        .listRowBackground(Color.dSurface)
      }
      .listSurface()
      .environment(\.editMode, .constant(.active))
      .navigationTitle(scene.name.isEmpty ? "New scene" : scene.name)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            session.scenes.save(scene)
            Haptic.success()
            dismiss()
          }
          .disabled(!ready)
        }
      }
      .navigationDestination(isPresented: $adding) {
        ControlChooser(panel: panel) { item in
          withAnimation(.dSmooth) { scene.steps.append(SceneStep.make(item)) }
        }
      }
    }
    .interactiveDismissDisabled(!scene.steps.isEmpty)
  }

  private var symbolPicker: some View {
    let tint = Color.item(scene.color)
    return ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(Self.symbols, id: \.self) { name in
          let on: Bool = scene.symbol == name
          Button {
            withAnimation(.dSnappy) { scene.symbol = name }
            Haptic.select()
          } label: {
            Image(systemName: name).font(.system(size: 17, weight: .semibold))
              .foregroundStyle(on ? Color.dSurface : tint)
              .frame(width: 40, height: 40)
              .background(Circle().fill(on ? tint : tint.opacity(0.14)))
          }
          .buttonStyle(.borderless)
          .accessibilityLabel(name.replacingOccurrences(of: ".", with: " "))
          .accessibilityAddTraits(on ? .isSelected : [])
        }
      }
      .padding(.vertical, 2)
    }
  }

  private var colorPicker: some View {
    HStack(spacing: 10) {
      ForEach(Self.colors, id: \.self) { rgb in
        let on: Bool = scene.color == rgb
        Button {
          withAnimation(.dSnappy) { scene.color = rgb }
          Haptic.select()
        } label: {
          Circle().fill(Color.item(rgb)).frame(width: 28, height: 28)
            .overlay { Circle().strokeBorder(Color.dSurface, lineWidth: on ? 3 : 0) }
            .overlay { Circle().stroke(Color.item(rgb), lineWidth: on ? 2 : 0) }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Colour \((Self.colors.firstIndex(of: rgb) ?? 0) + 1)")
        .accessibilityAddTraits(on ? .isSelected : [])
      }
    }
  }
}

private struct StepRow: View {
  @Binding var step: SceneStep
  let item: PanelItem?
  let panel: Panel

  var body: some View {
    HStack(spacing: 12) {
      if let item {
        let state: ItemState? = step.state.flatMap { item.states.indices.contains($0) ? item.states[$0] : nil }
        GlyphView(
          panel: panel, key: state?.icon ?? item.icon, tint: .item(state?.color ?? item.color), size: 22)
        Text(item.name).foregroundStyle(Color.dText).lineLimit(1).minimumScaleFactor(0.8)
        Spacer(minLength: 6)
        target(item)
      } else {
        Image(systemName: "questionmark.circle").foregroundStyle(Color.dWarning)
        Text(step.name).foregroundStyle(Color.dText)
        Spacer(minLength: 6)
        Text("No longer on the car").font(.footnote).foregroundStyle(Color.dMuted)
      }
    }
  }

  @ViewBuilder private func target(_ item: PanelItem) -> some View {
    if item.kind == .button {
      Picker("Target", selection: Binding(get: { step.state ?? 0 }, set: { step.state = $0 })) {
        ForEach(Array(item.states.enumerated()), id: \.offset) { i, state in
          Text(state.name.isEmpty ? "Press" : state.name).tag(i)
        }
      }
      .labelsHidden().pickerStyle(.menu)
    } else {
      let value: Int = step.value ?? item.min
      Text(item.text(for: value)).monospacedDigit().foregroundStyle(Color.dMuted)
        .contentTransition(.numericText())
      Stepper(
        "Target",
        onIncrement: { change(item, value + jump(item)) },
        onDecrement: { change(item, value - jump(item)) }
      )
      .labelsHidden()
    }
  }

  private func jump(_ item: PanelItem) -> Int {
    item.max - item.min > 50 * item.step ? item.step * 5 : item.step
  }
  private func change(_ item: PanelItem, _ to: Int) {
    withAnimation(.dSnappy) { step.value = item.snap(Double(to)) }
  }
}

private struct ControlChooser: View {
  let panel: Panel
  let add: (PanelItem) -> Void
  @State private var search = ""
  @State private var added: [Int: Int] = [:]

  var body: some View {
    List {
      ForEach(panel.sections) { section in
        let items: [PanelItem] = section.items.filter { item in
          item.kind != .gauge && (search.isEmpty || item.name.localizedCaseInsensitiveContains(search))
        }
        if !items.isEmpty {
          Section(section.name) { ForEach(items) { item in row(item) } }
            .listRowBackground(Color.dSurface)
        }
      }
    }
    .listSurface()
    .searchable(text: $search, prompt: "Find a control")
    .navigationTitle("Add controls")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func row(_ item: PanelItem) -> some View {
    Button {
      add(item)
      added[item.id, default: 0] += 1
      Haptic.tap()
    } label: {
      HStack(spacing: 12) {
        GlyphView(panel: panel, key: item.icon, tint: .item(item.color), size: 22)
        Text(item.name).foregroundStyle(Color.dText)
        Spacer()
        Image(systemName: added[item.id] == nil ? "plus.circle" : "checkmark.circle.fill")
          .foregroundStyle(added[item.id] == nil ? Color.dAccent : Color.dSuccess)
          .contentTransition(.symbolEffect(.replace))
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}
