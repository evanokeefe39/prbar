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
    struct Viewer: Decodable {
      let id: String
      let pullRequests: Page
    }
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
        id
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

  private struct Cache: Codable {
    let viewerID: String
    let syncStartedAt: Date
    let cutoff: Date
    var merges: [String: Date]

    static var url: URL? {
      FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("PRBar", isDirectory: true)
        .appendingPathComponent("merges-v1.json")
    }

    static func read(now: Date, cutoff: Date) -> Cache? {
      guard let url, let data = try? Data(contentsOf: url),
        var cache = try? JSONDecoder().decode(Cache.self, from: data),
        !cache.viewerID.isEmpty, cache.syncStartedAt <= now, cache.cutoff <= cutoff,
        cache.cutoff <= cache.syncStartedAt,
        cache.merges.allSatisfy({ !$0.key.isEmpty && $0.value >= cache.cutoff && $0.value <= now })
      else { return nil }
      if cache.cutoff < cutoff {
        cache.merges = cache.merges.filter { $0.value >= cutoff }
      }
      return cache
    }

    func save() throws {
      guard let url = Self.url else { throw CocoaError(.fileNoSuchFile) }
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
  }

  // Last known viewer only; the first network page establishes the current account.
  static func cachedDates() -> [Date]? {
    let now = Date()
    let cutoff = Period.month.starts(in: .current, now: now)[0]
    guard let cache = Cache.read(now: now, cutoff: cutoff) else { return nil }
    return Array(cache.merges.values)
  }

  private static func load() throws -> [Date] {
    let startedAt = Date()
    let cutoff = Period.month.starts(in: .current, now: startedAt)[0]
    var viewer = try request(after: nil)
    let viewerID = viewer.id
    guard !viewerID.isEmpty else { throw Failure.response }
    var cache = Cache(viewerID: viewerID, syncStartedAt: startedAt, cutoff: cutoff, merges: [:])
    var since = cutoff
    if let previous = Cache.read(now: startedAt, cutoff: cutoff), previous.viewerID == viewerID {
      cache.merges = previous.merges
      // Replay five minutes for clock skew and delayed updates, including boundary ties.
      since = max(cutoff, previous.syncStartedAt.addingTimeInterval(-300))
    }

    #if DEBUG
      var pages = 0
      defer { print("GitHub pages: \(pages)") }
    #endif
    var cursors = Set<String>()
    pagination: while true {
      #if DEBUG
        pages += 1
      #endif
      let page = viewer.pullRequests
      for node in page.nodes {
        // Older merges can still have recent updates.
        if node.updatedAt < since { break pagination }
        guard !node.id.isEmpty else { throw Failure.response }
        if node.mergedAt >= cutoff { cache.merges[node.id] = node.mergedAt }
      }
      guard page.pageInfo.hasNextPage else { break }
      guard let next = page.pageInfo.endCursor, !next.isEmpty, cursors.insert(next).inserted
      else { throw Failure.response }
      viewer = try request(after: next)
      guard viewer.id == viewerID else { throw Failure.response }
    }

    // Publish the watermark and results together, only after successful pagination.
    do { try cache.save() } catch {
      #if DEBUG
        print("Could not save GitHub cache: \(error.localizedDescription)")
      #endif
    }
    return Array(cache.merges.values)
  }

  private static func request(after cursor: String?) throws -> Response.Viewer {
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
    return response.data.viewer
  }
}
