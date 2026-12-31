import Foundation

func placeTests() {
  links()
  sending()
  sounds()
  timeLeft()
}

private func links() {
  for text in [
    "https://maps.app.goo.gl/AbC123", "http://goo.gl/maps/xyz", "https://www.google.com/maps/place/X/@25.1,55.2,17z", "https://www.google.com.tr/maps?q=1,2",
    "https://maps.google.de/?q=x", "https://maps.apple.com/?ll=25.1,55.2", "https://maps.apple/p/abc", "https://waze.com/ul?ll=1,2", "https://ul.waze.com/ul?ll=1,2",
    "https://www.openstreetmap.org/#map=12/1/2", "https://wego.here.com/?map=1,2", "https://www.bing.com/maps?cp=1~2", "https://yandex.com/maps/?ll=1,2", "geo:25.1,55.2",
    "google.navigation:q=25.1,55.2", "Meet here: https://maps.app.goo.gl/AbC123.", "Name\nhttps://maps.app.goo.gl/AbC123\n", "25.1972, 55.2744", "25.1972,55.2744", "-33.86 151.21",
    "(25.1972, 55.2744)", "25.1972° N, 55.2744° E", "25°11'50\"N 55°16'28\"E", "25°11'50.4''N, 55°16′28″E",
  ] { check(MapLink.isPlace(text), text) }
  for text in [
    "", "hello", "https://example.com/maps", "https://www.google.com/search?q=maps", "https://goo.gl/abc", "https://maps.app.goo.gl/", "12, 13", "1.5, 2.5", "3.14159", "95.123, 12.123",
    "25.1972, 195.2744", "Call me at 25.1972, 55.2744 or later", "https://maps.app.goo.gl/a https://maps.app.goo.gl/b", "https://evil.com/?u=https://maps.app.goo.gl.evil.com/x",
    "https://notwaze.com/ul", "2026.12.29, 10.30", "geo:", "https://google.evil.com/maps", "https://bing.com/search", String(repeating: "a", count: 3000),
  ] { check(!MapLink.isPlace(text), text) }
  let south = MapLink.pair("33°51'36\"S 151°12'36\"E")!
  check(abs(south.lat + 33.86) < 0.001 && abs(south.lon - 151.21) < 0.001)
  equal(MapLink.pair("25.10 S 55.20 W")?.lat, -25.1)
  // Short links are asked for over https, at their own servers only.
  equal(MapLink.question("http://goo.gl/maps/xyz")?.absoluteString, "https://goo.gl/maps/xyz")
  equal(MapLink.question("https://user:pw@maps.app.goo.gl:81/x")?.absoluteString, "https://maps.app.goo.gl/x")
  check(MapLink.question("https://www.google.com/maps/place/X") == nil)
  func step(_ text: String) -> MapLink.Step { MapLink.step(to: URL(string: text)!) }
  equal(step("https://www.google.com/maps/place/X"), .found(URL(string: "https://www.google.com/maps/place/X")!))
  equal(step("https://consent.google.com/m?continue=https://www.google.com/maps/place/X&gl=DE"), .found(URL(string: "https://www.google.com/maps/place/X")!))
  equal(step("https://maps.app.goo.gl/y"), .ask(URL(string: "https://maps.app.goo.gl/y")!))
  equal(step("https://example.com/"), .nowhere)
  equal(step("http://www.google.com/maps/place/X"), .nowhere)
}

private func sending() {
  let (world, session, link) = connected(.bluetooth) {
    $0.hold = ["location.open"]
  }
  let places = session.places
  func answer(_ row: Row) { link.say(row.merging(["type": row["code"] == nil ? "location.result" : "error", "re": link.last("location.open").int("id")]) { a, _ in a }) }
  places.send(lat: 25.19721, lon: 55.27437, name: "Tower")
  let first = link.last("location.open")
  equal(first.str("name"), "Tower")
  equal(first.num("lat"), 25.19721)
  equal(places.last?.state, .sending)
  check(UUID(uuidString: first.str("item"))?.uuidString.lowercased() == first.str("item"))
  answer(["state": "opened", "app": "Maps", "how": "pin", "item": first.str("item")])
  equal(places.last?.state, .opened(app: "Maps", guidance: false))
  equal(session.toasts.last?.text, "Opened in Maps")
  // From the clipboard once per run, and never what is no place; what was sent by hand is not sent again.
  check(!places.clipboard("hello") && places.clipboard(" https://maps.app.goo.gl/AbC \n") && !places.clipboard("https://maps.app.goo.gl/AbC"))
  equal(link.last("location.open").str("text"), "https://maps.app.goo.gl/AbC")
  answer(["state": "waiting", "why": "asleep"])
  equal(places.last?.state, .waiting(camera: false))
  link.say(["type": "location.opened", "item": "other", "app": "Maps"])
  equal(places.last?.state, .waiting(camera: false))
  link.say(["type": "location.opened", "item": link.last("location.open").str("item"), "app": "Maps"])
  equal(places.last?.state, .opened(app: "Maps", guidance: false))
  places.send(text: "25.1972, 55.2744")
  check(!places.clipboard("25.1972, 55.2744"))
  // Too fast: once more by itself, under the same name.
  let item = link.last("location.open").str("item"), asked = link.all("location.open").count
  answer(["code": "rate_limited", "message": "Slowly"])
  world.timers.pass(3)
  equal(link.all("location.open").count, asked + 1)
  equal(link.last("location.open").str("item"), item)
  // The link goes before the answer: the next one carries it, still the same.
  link.fail()
  equal(places.last?.state, .queued)
  world.timers.pass(8)
  let next = world.live.last!
  check(next !== link)
  equal(next.last("location.open").str("item"), item)
  next.say(["type": "location.result", "re": next.last("location.open").int("id"), "state": "not_understood"])
  equal(places.last?.state, .notUnderstood)
  // The owner's switch.
  next.say(["type": "allows.changed", "allows": ["controls"], "off": ["location", "talk"]])
  check(session.offers("location") && !session.can("location"))
  places.send(text: "25.2972, 55.2744")
  equal(places.last?.state, .refused(OwnerSwitch.line("location")))
  check(!places.clipboard("https://maps.app.goo.gl/new"))
  equal(next.all("location.open").count, 1)
  // Without a car it waits.
  session.disconnect()
  check(session.off.isEmpty)
  places.send(text: "https://maps.app.goo.gl/later")
  equal(places.last?.state, .queued)

  // A short link is followed by the phone when it can.
  let (_, other, line) = connected(.wifi) {
    $0.hold = ["location.open"]
    $0.services.expand = { url, done in done(url.absoluteString.hasSuffix("/x") ? URL(string: "https://www.google.com/maps/place/X") : nil) }
  }
  other.places.send(text: "https://maps.app.goo.gl/x")
  equal(line.last("location.open").str("text"), "https://www.google.com/maps/place/X")
  other.places.send(text: "https://maps.app.goo.gl/y")
  equal(line.last("location.open").str("text"), "https://maps.app.goo.gl/y")
}

private func sounds() {
  let (world, session, link) = connected(.wifi) { $0.hold = ["sounds.play"] }, sounds = session.sounds
  func answer(_ row: Row) { link.say(row.merging(["type": row["code"] == nil ? "sounds.play.result" : "error", "re": link.last("sounds.play").int("id")]) { a, _ in a }) }
  sounds.play("horn", inside: false)
  equal(link.last("sounds.play").str("place"), "outside")
  check(link.last("sounds.play")["volume"] == nil && sounds.playing == "horn")
  answer(["ok": true, "volume": 55])
  equal(sounds.volume, 55)
  sounds.set(volume: 70)
  equal(link.last("sounds.volume").int("volume"), 70)
  link.say(["type": "sounds.ended"])
  equal(sounds.playing, "")
  sounds.set(volume: 40)
  equal(link.all("sounds.volume").count, 1)
  sounds.play("bell", inside: true)
  equal(link.last("sounds.play").int("volume"), 40)
  answer(["code": "failed", "message": "Asleep"])
  check(sounds.playing.isEmpty && sounds.problem == "Asleep")
  sounds.play("bell", inside: true)
  link.say(["type": "allows.changed", "allows": ["controls"], "off": ["sounds"]])
  equal(sounds.playing, "")
  sounds.play("bell", inside: true)
  equal(sounds.problem, OwnerSwitch.line("sounds"))
  world.timers.pass(1)
}

private func timeLeft() {
  let told = Date(timeIntervalSince1970: 1000)
  func at(_ minutes: Double) -> Date { told.addingTimeInterval(minutes * 60) }
  let eta = ChargeEta(["at": 5, "limit": 42, "full": 184], told)!
  equal(eta.main(told)?.minutes, 42)
  check(eta.main(at(10.5))! == (true, 32) && eta.main(at(500))! == (true, 0) && eta.main(at(-50))! == (true, 42))
  equal(ChargeEta(["full": 10], told)?.main(told)?.toLimit, false)
  check(ChargeEta([:], told) == nil && ChargeEta(["limit": NSNull(), "full": -5], told) == nil)
  equal([0, 1, 59, 60, 61, 63, 184, 1440].map(ChargeEta.words), ["any moment", "1 min", "59 min", "1 h", "1 h", "1 h 5 min", "3 h 5 min", "24 h"])
  let (_, session, link) = connected(.wifi)
  func say(_ whole: Bool, _ row: Row) { link.say(["type": "charge", "whole": whole, "charge": row]) }
  say(true, ["plugged": true, "state": 1, "soc": 60, "limit": 80, "eta": NSNull()])
  equal(session.charge.left(), "Working out the time")
  say(false, ["eta": ["at": 1, "limit": 42, "full": 100] as Row])
  equal(session.charge.left(), "80% in 42 min · full in 1 h 40 min")
  equal(session.charge.left(short: true), "80% in 42 min")
  say(false, ["limit": NSNull(), "eta": ["at": 2, "limit": NSNull(), "full": 100] as Row])
  equal(session.charge.left(), "Full in 1 h 40 min")
  say(false, ["state": 4])
  check(session.charge.eta == nil && session.charge.left().isEmpty)
}
