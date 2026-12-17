import SwiftUI

import UserNotifications

extension Color {
  static func adaptive(_ light: Int, _ dark: Int) -> Color {
    Color(
      uiColor: UIColor { traits in
        let rgb = traits.userInterfaceStyle == .dark ? dark : light
        return UIColor(
          red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
          blue: CGFloat(rgb & 255) / 255, alpha: 1)
      })
  }
  static let diaa = adaptive(0x087364, 0x3fc8aa)
  static let surface = adaptive(0xffffff, 0x192026)
  static let ground = adaptive(0xf4f7f8, 0x0f1418)
}
extension View {
  func card() -> some View {
    padding(18).background(
      Color.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
  }
}
@main struct DiaaRemote: App {
  @StateObject var session = Session()
  @AppStorage("theme") var theme = 0
  var body: some Scene {
    WindowGroup {
      Dashboard().environmentObject(session).tint(.diaa)
        .preferredColorScheme(theme == 0 ? nil : theme == 1 ? .light : .dark)
    }
  }
}
struct Dashboard: View {
  @EnvironmentObject var s: Session
  @Environment(\.scenePhase) var phase
  @AppStorage("strip") var strip = true
  @AppStorage("automatic") var automatic = true
  @AppStorage("alerts") var alerts = false
  @State private var launched = false
  var body: some View {
    NavigationSplitView {
      List(selection: $s.page) {
        Section {
          ForEach(Page.allCases.filter { $0.available(s.access) }) { p in
            NavigationLink(value: p) { Label(p.rawValue, systemImage: p.icon) }
          }
        } header: {
          VStack(alignment: .leading, spacing: 8) {
            Text("DIAA").font(.title.bold()).tracking(4).foregroundStyle(Color.diaa)
            Text(s.connection).textCase(nil).font(.caption)
          }.padding(.vertical, 12)
        }
      }.navigationTitle("Remote").navigationBarTitleDisplayMode(.inline)
    } detail: {
      VStack(spacing: 0) {
        if strip && s.ready && !s.ble && s.page != .status { StatusStrip() }
        if !s.notice.isEmpty {
          HStack {
            Text(s.notice)
            Spacer()
            Button("Dismiss") { s.notice = "" }
          }.padding().background(Color.diaa.opacity(0.12))
        }
        content.frame(maxWidth: .infinity, maxHeight: .infinity)
      }.background(Color.ground).navigationTitle((s.page ?? .cars).rawValue)
        .toolbar {
          if s.ready {
            Button(
              s.ble ? "Bluetooth LE" : "Wi-Fi",
              systemImage: s.ble ? "antenna.radiowaves.left.and.right" : "wifi"
            ) { s.page = .cars }
          }
        }
    }
    .onChange(of: s.page) { _, _ in s.pageChanged() }
    .onChange(of: strip) { _, _ in s.watches() }
    .onChange(of: alerts) { _, _ in s.watches() }
    .onChange(of: s.picture) { _, _ in s.videoPresentationChanged() }
    .onAppear {
      s.companion.writeClipboard = { text in
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
      }
      s.companion.foreground(phase == .active)
      guard !launched else { return }
      launched = true
      s.discover()
      if automatic, let id = UserDefaults.standard.string(forKey: "lastCar"),
        let car = s.cars.first(where: { $0.id == id })
      {
        s.saved(car)
      }
    }
    .onChange(of: phase) { _, state in
      s.companion.foreground(state == .active)
      if state == .background {
        s.monitorForeground(false)
        s.resumeCar = s.active ?? s.expected ?? s.retryCar ?? s.pendingRadio
        s.reset()
        s.stopScan()
        s.browser?.cancel()
        s.browser = nil
      } else if state == .active {
        s.monitorForeground(true)
        s.discover()
        if let car = s.resumeCar {
          s.resumeCar = nil
          s.saved(car, automatic: true)
        }
      }
    }
    .fullScreenCover(isPresented: $s.picture) {
      FullScreenVideo(camera: s.cameraVideo).environmentObject(s).preferredColorScheme(.dark)
        .tint(.diaa).interactiveDismissDisabled()
    }
    .alert(
      "Diaa Remote",
      isPresented: Binding(
        get: { !s.issue.isEmpty && !s.picture }, set: { if !$0 { s.issue = "" } })
    ) {
      Button("OK") { s.issue = "" }
    } message: {
      Text(s.issue)
    }
  }
  @ViewBuilder var content: some View {
    if !s.ready && s.page != .settings && s.page != .companion {
      Garage()
    } else {
      switch s.page ?? .cars {
      case .cars: Garage()
      case .settings: Preferences()
      case .companion: CompanionView(board: s.companion)
      case .controls, .status: Panel(status: s.page == .status).id(s.page)
      case .screen: ScreenPreview()
      case .cameras:
        List(s.cameraList.indices, id: \.self) { i in
          let c = s.cameraList[i]
          Button {
            s.play(c.str("id"))
          } label: {
            Label {
              VStack(alignment: .leading) {
                Text(c.str("name"))
                Text("\(c.str("group")) · \(c.int("width")) × \(c.int("height"))  \(c.str("note"))")
                  .font(.caption).foregroundStyle(.secondary)
              }
            } icon: {
              Image(systemName: "video")
            }
          }
        }.task { if s.cameraList.isEmpty { s.send("camera.list") { _ in } } }
          .disabled(s.openingVideo)
          .overlay { if s.openingVideo { ProgressView("Opening camera…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
      default: Workspace(page: s.page ?? .trips).id(s.page)
      }
    }
  }
}
struct Garage: View {
  @EnvironmentObject var s: Session
  @State private var address = ""
  @State private var code = ""
  @State private var verified = false
  @State private var removing: Car?
  var body: some View {
    Form {
      Section {
        Label(s.connection, systemImage: s.ready ? "checkmark.circle.fill" : "car.side")
          .foregroundStyle(Color.diaa).font(.headline)
        if s.link != nil || s.retry != nil || s.pendingRadio != nil {
          Button(s.ready ? "Disconnect" : "Cancel connection") { s.disconnect() }
        }
      }
      if s.pairing {
        Section("Pair with \(s.hello.str("name"))") {
          if !s.ble {
            Text(s.pin.uppercased()).font(.system(.body, design: .monospaced)).textSelection(
              .enabled)
            Toggle("Matches the SHA-256 fingerprint on the car", isOn: $verified)
          }
          if !s.addNetwork { SecureField("Six-digit code", text: $code).keyboardType(.numberPad) }
          Button(s.addNetwork ? "Trust this network certificate" : "Pair this device") {
            s.pair(code)
            code = ""
          }.disabled((!s.addNetwork && code.count != 6) || (!s.ble && !verified))
        }.onDisappear {
          code = ""
          verified = false
        }
      } else {
        if !s.cars.isEmpty {
          Section("Saved cars") {
            ForEach(s.cars) { car in
              HStack {
                Button(car.name) { s.saved(car) }.disabled(s.ready)
                Spacer()
                Button("Forget", role: .destructive) { removing = car }
              }.buttonStyle(.borderless)
            }
          }
        }
        if !s.ready {
          Section("Local network") {
            ForEach(s.nearby.keys.sorted(), id: \.self) { name in
              Button(name) { s.connect(endpoint: s.nearby[name]) }
            }
            HStack {
              TextField("IP address or host", text: $address).autocorrectionDisabled()
                .textInputAutocapitalization(.never)
              Button("Connect") {
                s.connect(host: address.trimmingCharacters(in: .whitespacesAndNewlines))
              }
            }
          }
          Section("Bluetooth LE") {
            Button(s.radioState) { s.scan() }
            ForEach(Array(s.radios.keys), id: \.self) { id in
              if let p = s.radios[id] {
                Button((p.name ?? "DiaaTool") + " · " + String(id.uuidString.prefix(6))) {
                  s.connect(peer: p)
                }
              }
            }
            Text("Controls and vehicle data. Switch to Wi-Fi for live video.").font(.footnote)
              .foregroundStyle(.secondary)
          }
          Section("First connection") {
            Text(
              "On the car, open DiaaTool → Remote and enable the receiver and your link. Tap Pair new device before connecting. For both links, pair over Wi-Fi first, then select the same car in Bluetooth."
            )
          }
        }
      }
    }
    .confirmationDialog(
      "Forget \(removing?.name ?? "")?",
      isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
      presenting: removing
    ) { car in
      Button(
        s.active?.id == car.id ? "Unpair on both devices" : "Remove locally", role: .destructive
      ) { s.forget(car) }
    }
  }
}
struct Preferences: View {
  @AppStorage("theme") var theme = 0
  @AppStorage("strip") var strip = true
  @AppStorage("automatic") var automatic = true
  @AppStorage("avc") var avc = false
  @AppStorage("mouse") var mouse = true
  @AppStorage("alerts") var alerts = false
  @EnvironmentObject var s: Session
  var body: some View {
    Form {
      Section("Appearance") {
        Picker("Theme", selection: $theme) {
          Text("System").tag(0)
          Text("Light").tag(1)
          Text("Dark").tag(2)
        }
        Toggle("Live status bar", isOn: $strip)
      }
      Section("Connection") {
        Toggle("Connect at launch", isOn: $automatic)
        Toggle("Use H.264 only", isOn: $avc)
        Toggle("Right-click for Back, middle-click for Home", isOn: $mouse)
        Toggle("Charging notices", isOn: $alerts).onChange(of: alerts) { _, enabled in
          if enabled {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) {
              ok, _ in
              DispatchQueue.main.async {
                if !ok { s.notice = "System notifications unavailable. In-app notices remain on." }
              }
            }
          }
        }
        Text(
          "Notices require an active connection. The receiver disconnects when the app goes into the background."
        ).font(.footnote)
      }
      Section("Session") {
        ShareLink(item: s.history.joined(separator: "\n")) {
          Label("Share connection log", systemImage: "square.and.arrow.up")
        }
        ForEach(s.history.indices, id: \.self) { i in Text(s.history[i]).font(.caption.monospaced())
        }
      }
    }
  }
}
