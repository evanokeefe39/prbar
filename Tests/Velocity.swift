import Foundation

@main
struct VelocityTests {
  static func main() throws {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    c.firstWeekday = 2
    func d(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
      c.date(from: DateComponents(year: 2025, month: month, day: day, hour: hour, minute: minute))!
    }
    func series(_ period: Period, _ now: Date, _ dates: [Date] = []) -> Velocity {
      Velocity(period, dates: dates, now: now, calendar: c)
    }
    let six = d(3, 10, 6)
    let overnight = series(.day, d(3, 10, 5, 59), [d(3, 9, 6), d(3, 10), six])
    precondition(overnight.start == d(3, 9, 6) && overnight.end == six && overnight.total == 2)
    let reset = series(.day, six, [six.addingTimeInterval(-1), six])
    precondition(reset.total == 1 && reset.start == six && reset.end == d(3, 11))
    let day = series(
      .day, d(3, 10, 8, 30),
      [
        six, d(3, 10, 7), d(3, 10, 7, 1),
        d(3, 10, 8, 31), d(3, 9, 8, 30), d(3, 9, 8, 31),
      ])
    precondition(day.buckets.map(\.total) == [1, 3, 3] && day.change == "+200%")
    let hit = day.selection(day.fraction(d(3, 10, 7)))
    precondition(hit?.count == 2 && hit?.total == 3)
    precondition(day.selection(1) == nil && day.buckets.last?.end == day.now)
    let week = series(.week, d(3, 10, 12), [d(3, 8, 23), d(3, 9)])
    precondition(week.start == d(3, 9) && week.end == d(3, 16) && week.total == 1)
    precondition(week.priorCutoff == d(3, 3, 12) && week.change == "New")
    let month = series(.month, d(3, 31, 12), [d(2, 28, 23), d(3, 1)])
    precondition(month.start == d(3, 1) && month.end == d(4, 1) && month.previous == 1)
    precondition(month.priorCutoff == month.start && month.total == 1)
    precondition(GitHub.cacheCutoff(d(7, 20), calendar: c) == d(2, 1))
    let spring = series(.day, d(3, 9, 5, 30))
    precondition(spring.buckets.count == 23 && spring.change == "0%")
    let fall = series(.day, d(11, 2, 5, 30))
    precondition(fall.buckets.count == 25 && fall.priorCutoff == d(11, 1, 5, 30))
    var custom = AppSettings.standard
    func configured(_ period: Period, _ now: Date, _ dates: [Date] = []) -> Velocity {
      Velocity(period, dates: dates, now: now, settings: custom, calendar: c)
    }
    custom.day.startHour = 0
    custom.day.bucketMinutes = 15
    let midnight = configured(.day, d(3, 10, 0, 31), [d(3, 10), d(3, 10, 0, 15)])
    precondition(midnight.start == d(3, 10) && midnight.end == d(3, 11))
    precondition(midnight.buckets.map(\.count) == [1, 1, 0])
    precondition(midnight.selection(midnight.fraction(d(3, 10, 0, 15)))?.total == 2)
    custom.day.startHour = 23
    custom.day.bucketMinutes = 30
    let late = configured(.day, d(3, 10, 0, 10), [d(3, 8, 23), d(3, 9, 0, 11)])
    precondition(late.start == d(3, 9, 23) && late.end == d(3, 10, 23))
    precondition(late.buckets.count == 3 && late.previous == 1)
    custom.day.startHour = 2
    let gap = configured(.day, d(3, 9, 1, 59))
    precondition(gap.start == d(3, 8, 2) && gap.end == d(3, 9, 3))
    let afterGap = configured(.day, d(3, 10, 1), [d(3, 8, 2, 30)])
    precondition(afterGap.start == gap.end && afterGap.end == d(3, 10, 2))
    precondition(afterGap.previous == 1)
    custom.day.startHour = 1
    let repeated = configured(.day, d(11, 2, 1).addingTimeInterval(3600))
    precondition(repeated.start == d(11, 2, 1) && repeated.buckets.count == 3)

    for weekday in 1...7 {
      custom.week.startWeekday = weekday
      let window = configured(.week, d(3, 10, 12))
      precondition(c.component(.weekday, from: window.start) == weekday)
      precondition(window.start <= window.now && window.end > window.now)
    }
    custom.week.startWeekday = 2
    for hours in [1, 6, 12, 24] {
      custom.week.bucketHours = hours
      let monday = configured(.week, d(3, 10, 12))
      precondition(monday.start == d(3, 10) && monday.end == d(3, 17))
      precondition(monday.buckets.count == 1 + 12 / hours)
      precondition(monday.priorCutoff == d(3, 3, 12))
    }
    custom.week.startWeekday = 1
    for (month, day) in [(3, 9), (11, 2)] {
      let daily = configured(.week, d(month, day + 1, 1))
      precondition(daily.buckets.map(\.start) == [d(month, day), d(month, day + 1)])
    }
    custom.month.startDay = 28
    custom.month.bucketDays = 7
    let short = configured(.month, d(3, 10, 12), [d(2, 7, 12), d(2, 7, 13), d(3, 7)])
    precondition(short.start == d(2, 28) && short.end == d(3, 28))
    precondition(short.priorCutoff == d(2, 7, 12) && short.previous == 1)
    precondition(short.buckets.map(\.count) == [0, 1])
    let capped = configured(.month, d(4, 26), [d(3, 27, 23), d(3, 28)])
    precondition(capped.priorCutoff == d(3, 28) && capped.previous == 1 && capped.total == 1)
    print("Velocity tests passed")
    try settingsTests()
  }

  private static func settingsTests() throws {
    let suite = "PRBarTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    let url = root.appendingPathComponent("settings.json")
    let store = SettingsStore(fileURL: url, defaults: defaults)
    defaults.set(300, forKey: "refreshSeconds")
    let first = store.load()
    precondition(first.issue == nil && first.settings.refreshSeconds == 300)
    defaults.set(5, forKey: "refreshSeconds")
    precondition(store.load().settings.refreshSeconds == 300)
    var edited = first.settings
    edited.day.startHour = 23
    edited.day.bucketMinutes = 30
    edited.week.startWeekday = 7
    edited.week.bucketHours = 12
    edited.month.startDay = 28
    edited.month.bucketDays = 7
    for seconds in [5, 10, 15, 30, 60, 300, 600] {
      edited.refreshSeconds = seconds
      try store.save(edited)
      precondition(store.load().settings == edited)
    }
    let invalid: [(WritableKeyPath<AppSettings, Int>, Int)] = [
      (\.day.startHour, -1), (\.day.startHour, 24), (\.day.bucketMinutes, 10),
      (\.week.startWeekday, 0), (\.week.startWeekday, 8), (\.week.bucketHours, 2),
      (\.month.startDay, 0), (\.month.startDay, 29), (\.month.bucketDays, 2),
      (\.refreshSeconds, 4), (\.refreshSeconds, 90),
    ]
    var badFiles = [Data("{private-input".utf8), Data("{}".utf8), Data("null".utf8)]
    for (key, value) in invalid {
      var bad = edited
      bad[keyPath: key] = value
      badFiles.append(try JSONEncoder().encode(bad))
    }
    for bytes in badFiles {
      try bytes.write(to: url, options: .atomic)
      let rejected = store.load()
      precondition(rejected.settings == .standard && rejected.issue != nil)
      precondition(!rejected.issue!.localizedDescription.contains("private-input"))
      do {
        try store.save(edited)
        preconditionFailure("Saving over an invalid file must fail")
      } catch SettingsError.invalid {}
      let preserved = try Data(contentsOf: url)
      precondition(preserved == bytes)
    }
    defaults.set(1, forKey: "refreshSeconds")
    let clean = SettingsStore(fileURL: root.appendingPathComponent("new.json"), defaults: defaults)
    let created = clean.load()
    precondition(created.issue == nil && created.settings == .standard)
    print("Settings tests passed")
  }
}
