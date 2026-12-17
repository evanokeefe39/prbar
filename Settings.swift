import Foundation

enum RefreshInterval: Int, CaseIterable {
  case fiveSeconds = 5
  case tenSeconds = 10
  case fifteenSeconds = 15
  case thirtySeconds = 30
  case minute = 60
  case fiveMinutes = 300
  case tenMinutes = 600

  var title: String { rawValue < 60 ? "\(rawValue)s" : "\(rawValue / 60)m" }
}

enum DayBucket: Int, CaseIterable {
  case fifteenMinutes = 15
  case thirtyMinutes = 30
  case hour = 60

  var title: String { self == .hour ? "1 hour" : "\(rawValue) minutes" }
}

enum WeekBucket: Int, CaseIterable {
  case hour = 1
  case sixHours = 6
  case twelveHours = 12
  case day = 24

  var title: String {
    if self == .day { return "24 hours" }
    return rawValue == 1 ? "1 hour" : "\(rawValue) hours"
  }
}

enum MonthBucket: Int, CaseIterable {
  case day = 1
  case week = 7

  var title: String { self == .week ? "7 days" : "1 day" }
}

struct AppSettings: Codable, Equatable {
  struct Day: Codable, Equatable {
    var startHour = 6
    var bucketMinutes = 60
  }

  struct Week: Codable, Equatable {
    var startWeekday = 1
    var bucketHours = 24
  }

  struct Month: Codable, Equatable {
    var startDay = 1
    var bucketDays = 1
  }

  var refreshSeconds = 30
  var day = Day()
  var week = Week()
  var month = Month()

  static let standard = AppSettings()

  var refreshInterval: RefreshInterval {
    RefreshInterval(rawValue: refreshSeconds) ?? .thirtySeconds
  }

  func validate() throws {
    guard (0...23).contains(day.startHour) else {
      throw SettingsError.invalid("day.startHour must be a whole hour from 0 to 23.")
    }
    guard DayBucket(rawValue: day.bucketMinutes) != nil else {
      throw SettingsError.invalid("day.bucketMinutes must be 15, 30, or 60.")
    }
    guard (1...7).contains(week.startWeekday) else {
      throw SettingsError.invalid("week.startWeekday must be 1 (Sunday) through 7 (Saturday).")
    }
    guard WeekBucket(rawValue: week.bucketHours) != nil else {
      throw SettingsError.invalid("week.bucketHours must be 1, 6, 12, or 24.")
    }
    guard (1...28).contains(month.startDay) else {
      throw SettingsError.invalid("month.startDay must be 1 through 28.")
    }
    guard MonthBucket(rawValue: month.bucketDays) != nil else {
      throw SettingsError.invalid("month.bucketDays must be 1 or 7.")
    }
    guard RefreshInterval(rawValue: refreshSeconds) != nil else {
      throw SettingsError.invalid("refreshSeconds must be 5, 10, 15, 30, 60, 300, or 600.")
    }
  }

  static func decode(_ data: Data) throws -> AppSettings {
    let settings: AppSettings
    do {
      settings = try JSONDecoder().decode(Self.self, from: data)
    } catch {
      throw SettingsError.invalid("Check the JSON syntax and required integer fields.")
    }
    try settings.validate()
    return settings
  }
}

enum SettingsError: LocalizedError {
  case invalid(String)
  case writeFailed

  var errorDescription: String? {
    switch self {
    case .invalid(let detail): "\(detail) Fix settings.json while PRBar is quit."
    case .writeFailed: "Cannot save settings.json. Check folder permissions."
    }
  }
}

struct SettingsStore {
  struct Load {
    let settings: AppSettings
    let issue: SettingsError?
  }

  static var defaultFileURL: URL {
    let base =
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Application Support")
    return base.appendingPathComponent("PRBar", isDirectory: true)
      .appendingPathComponent("settings.json", isDirectory: false)
  }

  let fileURL: URL
  private let defaults: UserDefaults?

  init(fileURL: URL = SettingsStore.defaultFileURL, defaults: UserDefaults? = .standard) {
    self.fileURL = fileURL
    self.defaults = defaults
  }

  private func read() throws -> AppSettings? {
    do {
      return try AppSettings.decode(Data(contentsOf: fileURL))
    } catch CocoaError.fileReadNoSuchFile {
      return nil
    } catch let error as SettingsError {
      throw error
    } catch {
      throw SettingsError.invalid("Cannot read settings.json.")
    }
  }

  func load() -> Load {
    var settings = AppSettings.standard
    do {
      if let existing = try read() { return Load(settings: existing, issue: nil) }
      if let seconds = defaults?.integer(forKey: "refreshSeconds"),
        let legacy = RefreshInterval(rawValue: seconds)
      {
        settings.refreshSeconds = legacy.rawValue
      }
      try save(settings)
      return Load(settings: settings, issue: nil)
    } catch {
      return Load(settings: settings, issue: error as? SettingsError ?? .writeFailed)
    }
  }

  func save(_ settings: AppSettings) throws {
    try settings.validate()
    // Recheck the file on edit: it may have become unreadable since launch.
    _ = try read()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    var data = try encoder.encode(settings)
    data.append(0x0A)
    try FileManager.default.createDirectory(
      at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: fileURL, options: .atomic)
  }
}
