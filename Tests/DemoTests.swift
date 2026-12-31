import Foundation

/// Everything together over real bytes and queues, with the car inside the app.
func demoTests() {
  for wifi in [true, false] {
    let car = DemoCar(folder: "Tests/Vectors")
    car.pace = 0.01
    car.beat = 0.05
    let session = Session(car.services(timers: LiveTimers(), wifi: wifi))
    session.start()
    check(wait { session.online && session.controls.live && session.status.live }, "\(session.connection)")
    equal(session.kind, wifi ? .wifi : .bluetooth)
    equal(session.controls.items.count, 99)
    equal(session.status.items.count, 57)
    for item in session.status.items.values where item.placed { session.status.appear(item.id, for: "t") }
    for item in session.controls.items.values where item.placed { session.controls.appear(item.id, for: "t") }
    check(wait { session.status.items.values.allSatisfy { $0.current || !$0.placed } && session.controls.items.values.allSatisfy { $0.current || !$0.placed } })
    let speed = session.status.item(art: "speed")!, first = speed.live["speed"]
    check(wait { speed.live["speed"] != first })
    let button = session.controls.items[2]!, was = button.state
    session.press(button)
    check(wait { !button.busy && button.state != was })
    let refused = session.controls.items.values.first { $0.name == "Hill descent" }!
    session.press(refused)
    check(wait { refused.failure != nil } && refused.state == 0)
    // An edit on the car comes by itself; what stayed keeps its view model.
    let kept = session.controls.items[2]!
    car.queue.async { car.edit() }
    check(wait { session.controls.items[900] != nil && session.status.items[901] != nil })
    check(session.controls.items[3] == nil && session.controls.items[2] === kept)
    equal(session.controls.sections[0].items[1].name, "Seat massage")
    session.controls.appear(900, for: "t")
    check(wait { session.controls.items[900]?.current == true && session.controls.items[900]?.state == 1 })
    session.charge.watch(true, for: "t")
    check(wait { session.charge.history.count > 2 })
    check(wait { session.place != nil })
    session.measure(true, for: "a")
    session.measure(true, for: "b")
    session.measure(false, for: "b")
    check(wait { session.roundTrip != nil && session.bytesReceived > 1000 })
    session.measure(false, for: "a")
    if wifi {
      var trips = 0
      session.ask("trips.list", TripQuery(.all).row) { if case .success(let row) = $0 { trips = row.rows("rows").count } }
      check(wait { trips > 3 })
    }
    session.foreground(false)
    check(!session.online && !speed.current && speed.live["speed"] != nil)
    session.foreground(true)
    check(wait { session.online && speed.current })
    session.disconnect()
  }
  // Paired over Bluetooth, then into Wi-Fi's reach and out of it again.
  let car = DemoCar(folder: "Tests/Vectors")
  var services = car.services(timers: LiveTimers(), wifi: false, paired: false)
  let wifi = services.wifi as! DemoWifi
  services.deviceName = "Test"
  let session = Session(services)
  session.start()
  session.discover(true)
  check(wait { !session.found.isEmpty })
  session.connect(session.found[0])
  check(wait { session.pairing != nil })
  session.pair(code: "123456")
  check(wait { session.kind == .bluetooth })
  session.discover(false)
  wifi.set(true)
  check(wait { session.kind == .wifi && session.controls.live })
  wifi.set(false)
  car.drop("Wi-Fi was lost", only: "wifi")
  check(wait { session.kind == .bluetooth })
  check(wait { session.controls.live })
  equal(session.cars.count, 1)
  session.disconnect()
}
