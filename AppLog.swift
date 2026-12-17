import Foundation
import OSLog

// Messages are public in both sinks. Only use fixed labels and aggregate metrics.
struct AppLog: Sendable {
  static let app = AppLog("app")
  static let refresh = AppLog("refresh")
  static let cache = AppLog("cache")
  static let github = AppLog("github")
  static let settings = AppLog("settings")
  private static let enabled = CommandLine.arguments.dropFirst().contains("--debug")

  private let category: String
  private let logger: Logger

  private init(_ category: String) {
    self.category = category
    logger = Logger(subsystem: "local.prbar.PRBar", category: category)
  }

  func debug(_ message: @autoclosure () -> String) {
    guard Self.enabled else { return }
    let text = message()
    logger.debug("\(text, privacy: .public)")
    mirror("debug", text)
  }

  func error(_ message: String) {
    logger.error("\(message, privacy: .public)")
    if Self.enabled { mirror("error", message) }
  }

  private func mirror(_ level: String, _ message: String) {
    let line = "[PRBar][\(category)][\(level)] \(message)\n"
    try? FileHandle.standardError.write(contentsOf: Data(line.utf8))
  }
}
