import Foundation

@main
struct VelocityTests {
  static func main() {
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
    print("Velocity tests passed")
  }
}
