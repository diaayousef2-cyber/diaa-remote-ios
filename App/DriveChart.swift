import Charts
import SwiftUI

struct DriveChart: View {
  let rows: [Row]
  struct Drive: Identifiable {
    let id: Int
    let date: Date
    let distance: Double
  }
  var drives: [Drive] {
    rows.filter { !$0.flag("parked") }.prefix(24).compactMap { row -> Drive? in
      guard let value = row["km"] as? NSNumber else { return nil }
      return Drive(
        id: row.int("id"), date: Date(timeIntervalSince1970: Double(row.int("start")) / 1000),
        distance: value.doubleValue)
    }.reversed().map { $0 }
  }
  var body: some View {
    let entries = drives
    if !entries.isEmpty {
      Chart(entries) { drive in
        BarMark(x: .value("Drive", String(drive.id)), y: .value("km", drive.distance))
          .cornerRadius(4).foregroundStyle(Color.diaa.gradient)
          .accessibilityLabel(Text(drive.date.formatted()))
          .accessibilityValue(Text("\(drive.distance.formatted()) km"))
      }.chartXAxis(.hidden).frame(height: 140)
      HStack {
        if let first = entries.first {
          Text(first.date.formatted(date: .abbreviated, time: .omitted))
        }
        Spacer()
        if let last = entries.last { Text(last.date.formatted(date: .abbreviated, time: .omitted)) }
      }.font(.caption).foregroundStyle(.secondary)
    }
  }
}
