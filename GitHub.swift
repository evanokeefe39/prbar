import Foundation

enum Period: Int, CaseIterable {
  case day, week, month

  var title: String {
    switch self {
    case .day: "Day"
    case .week: "Week"
    case .month: "Month"
    }
  }

  private var settings: (unit: Calendar.Component, size: Int) {
    switch self {
    case .day: (.day, 14)
    case .week: (.weekOfYear, 8)
    case .month: (.month, 6)
    }
  }

  fileprivate func starts(in calendar: Calendar, now: Date) -> [Date] {
    let (unit, size) = settings
    let current = calendar.dateInterval(of: unit, for: now)!.start
    return (1 - size...0).map { calendar.date(byAdding: unit, value: $0, to: current)! }
  }

  func counts(_ dates: [Date]) -> [Int] {
    var calendar = Calendar.current
    calendar.firstWeekday = 2
    let now = Date()
    let boundaries = starts(in: calendar, now: now)
    var result = Array(repeating: 0, count: boundaries.count)
    for date in dates where date <= now {
      if let index = boundaries.lastIndex(where: { $0 <= date }) {
        result[index] += 1
      }
    }
    return result
  }
}

enum GitHub {
  private enum Failure: LocalizedError {
    case unavailable, request, response

    var errorDescription: String? {
      switch self {
      case .unavailable: "Could not start GitHub CLI. Check your Homebrew installation."
      case .request: "GitHub request failed. Check your connection and gh auth status."
      case .response: "Unexpected GitHub response. Try refreshing."
      }
    }
  }

  private struct Response: Decodable {
    struct ViewerData: Decodable { let viewer: Viewer }
    struct Viewer: Decodable { let pullRequests: Page }
    struct Page: Decodable {
      let nodes: [Node]
      let pageInfo: PageInfo
    }
    struct Node: Decodable {
      let id: String
      let mergedAt: Date
      let updatedAt: Date
    }
    struct PageInfo: Decodable {
      let hasNextPage: Bool
      let endCursor: String?
    }
    struct GraphError: Decodable {}
    let errors: [GraphError]?
    let data: ViewerData
  }

  private static let query = """
    query($cursor: String) {
      viewer {
        pullRequests(first: 100, after: $cursor, states: [MERGED],
                     orderBy: {field: UPDATED_AT, direction: DESC}) {
          nodes { id mergedAt updatedAt }
          pageInfo { hasNextPage endCursor }
        }
      }
    }
    """

  static func fetch() async throws -> [Date] {
    try await withCheckedThrowingContinuation { continuation in
      DispatchQueue.global(qos: .utility).async {
        continuation.resume(with: Result { try load() })
      }
    }
  }

  private static func load() throws -> [Date] {
    let cutoff = Period.month.starts(in: .current, now: Date())[0]
    var cursor: String?
    var seen = Set<String>()
    var dates: [Date] = []
    while true {
      let page = try request(after: cursor)
      for node in page.nodes {
        // Older merges can still have recent updates.
        if node.updatedAt < cutoff { return dates }
        if node.mergedAt >= cutoff, seen.insert(node.id).inserted {
          dates.append(node.mergedAt)
        }
      }
      guard page.pageInfo.hasNextPage else { return dates }
      guard let next = page.pageInfo.endCursor, next != cursor else { throw Failure.response }
      cursor = next
    }
  }

  private static func request(after cursor: String?) throws -> Response.Page {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/gh")
    var arguments = ["api", "graphql", "-f", "query=\(query)"]
    if let cursor { arguments += ["-f", "cursor=\(cursor)"] }
    process.arguments = arguments
    let output = Pipe()
    process.standardOutput = output
    process.standardInput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { throw Failure.unavailable }
    let bytes = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw Failure.request }

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let response = try? decoder.decode(Response.self, from: bytes),
      response.errors?.isEmpty != false
    else { throw Failure.response }
    return response.data.viewer.pullRequests
  }
}
