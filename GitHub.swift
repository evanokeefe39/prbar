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
}

extension AppSettings {
  // Resolve each local date independently. A skipped hour must not shift adjacent resets.
  func dayStart(containing date: Date, calendar c: Calendar) -> Date {
    c.date(
      bySettingHour: day.startHour, minute: 0, second: 0, of: date,
      matchingPolicy: .nextTime, repeatedTimePolicy: .first)!
  }

  func start(of period: Period, at now: Date, calendar c: Calendar) -> Date {
    switch period {
    case .day:
      let configured = dayStart(containing: now, calendar: c)
      if configured <= now { return configured }
      let yesterday = c.date(byAdding: .day, value: -1, to: c.startOfDay(for: now))!
      return dayStart(containing: yesterday, calendar: c)
    case .week:
      let today = c.startOfDay(for: now)
      let weekday = c.component(.weekday, from: today)
      let back = (weekday - week.startWeekday + 7) % 7
      return c.date(byAdding: .day, value: -back, to: today)!
    case .month:
      let today = c.startOfDay(for: now)
      var parts = c.dateComponents([.year, .month], from: today)
      parts.day = month.startDay
      let thisMonth = c.startOfDay(for: c.date(from: parts) ?? today)
      guard thisMonth > now else { return thisMonth }
      return c.startOfDay(for: c.date(byAdding: .month, value: -1, to: thisMonth)!)
    }
  }

  func nextBucket(after date: Date, period: Period, calendar c: Calendar) -> Date {
    switch period {
    case .day:
      return c.date(byAdding: .minute, value: day.bucketMinutes, to: date)!
    case .week where week.bucketHours == 1:
      // Both copies of a repeated hour have their own bucket.
      return c.date(byAdding: .hour, value: 1, to: date)!
    case .week:
      let hour = (c.component(.hour, from: date) / week.bucketHours + 1) * week.bucketHours
      if hour == 24 { return c.dateInterval(of: .day, for: date)!.end }
      return c.date(bySettingHour: hour, minute: 0, second: 0, of: date)!
    case .month:
      return c.startOfDay(for: c.date(byAdding: .day, value: month.bucketDays, to: date)!)
    }
  }
}

struct Velocity {
  struct Bucket {
    let start: Date
    let end: Date
    let count: Int
    let total: Int
  }

  let start: Date
  let end: Date
  let now: Date
  let priorCutoff: Date
  let previous: Int
  let buckets: [Bucket]
  var total: Int { buckets.last?.total ?? 0 }
  var change: String {
    guard previous > 0 else { return total == 0 ? "0%" : "New" }
    let percent = Int((100 * Double(total - previous) / Double(previous)).rounded())
    return (percent > 0 ? "+" : "") + "\(percent)%"
  }

  func fraction(_ date: Date) -> Double {
    date.timeIntervalSince(start) / end.timeIntervalSince(start)
  }

  func selection(_ position: Double) -> Bucket? {
    guard position >= 0, position <= fraction(now) else { return nil }
    return buckets.last { fraction($0.start) <= position }
  }

  init(
    _ period: Period, dates: [Date], now: Date, settings: AppSettings = .standard,
    calendar c: Calendar = .current
  ) {
    self.now = now
    let first = settings.start(of: period, at: now, calendar: c)
    start = first
    let prior: Date
    switch period {
    case .day:
      let yesterday = c.date(byAdding: .day, value: -1, to: c.startOfDay(for: first))!
      prior = settings.dayStart(containing: yesterday, calendar: c)
      end = c.isDate(first, inSameDayAs: now)
        ? c.dateInterval(of: .day, for: now)!.end
        : settings.dayStart(containing: now, calendar: c)
    case .week:
      prior = c.startOfDay(for: c.date(byAdding: .day, value: -7, to: first)!)
      end = c.startOfDay(for: c.date(byAdding: .day, value: 7, to: first)!)
    case .month:
      prior = c.startOfDay(for: c.date(byAdding: .month, value: -1, to: first)!)
      end = c.startOfDay(for: c.date(byAdding: .month, value: 1, to: first)!)
    }
    // Shift by the prior window's number of local dates, not by elapsed seconds
    // or the named month. Custom months can straddle February in either direction.
    let days = c.dateComponents([.day], from: c.startOfDay(for: prior), to: c.startOfDay(for: first)).day!
    let cutoff = min(first, c.date(byAdding: .day, value: -days, to: now)!)
    priorCutoff = cutoff
    var baseline = 0
    var starts = [first]
    var boundary = settings.nextBucket(after: first, period: period, calendar: c)
    while boundary <= now {
      starts.append(boundary)
      boundary = settings.nextBucket(after: boundary, period: period, calendar: c)
    }
    var counts = Array(repeating: 0, count: starts.count)
    for date in dates where date >= prior && date <= now {
      if date < first {
        if date <= cutoff { baseline += 1 }
      } else if let index = starts.lastIndex(where: { $0 <= date }) {
        counts[index] += 1
      }
    }
    previous = baseline
    var sum = 0
    buckets = starts.indices.map { i in
      sum += counts[i]
      return Bucket(
        start: starts[i], end: i + 1 < starts.count ? starts[i + 1] : now,
        count: counts[i], total: sum)
    }
  }
}

enum GitHub {
  static func cacheCutoff(_ now: Date, calendar: Calendar = .current) -> Date {
    let month = calendar.dateInterval(of: .month, for: now)!.start
    return calendar.date(byAdding: .month, value: -5, to: month)!
  }
  private enum Failure: String, LocalizedError {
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
        let result = Result { try load() }
        if case .failure(let error) = result {
          let stage = (error as? Failure)?.rawValue ?? "unknown"
          AppLog.github.error("sync failed stage=\(stage)")
        }
        continuation.resume(with: result)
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
      var cache: Cache
      do {
        guard let url else {
          AppLog.cache.error("read failed stage=location")
          return nil
        }
        cache = try JSONDecoder().decode(Cache.self, from: Data(contentsOf: url))
      } catch CocoaError.fileReadNoSuchFile {
        AppLog.cache.debug("miss")
        return nil
      } catch {
        AppLog.cache.error("rejected stage=read_or_decode")
        return nil
      }
      guard
        !cache.viewerID.isEmpty, cache.syncStartedAt <= now, cache.cutoff <= cutoff,
        cache.cutoff <= cache.syncStartedAt,
        cache.merges.allSatisfy({ !$0.key.isEmpty && $0.value >= cache.cutoff && $0.value <= now })
      else {
        AppLog.cache.debug("rejected reason=validation")
        return nil
      }
      if cache.cutoff < cutoff {
        cache.merges = cache.merges.filter { $0.value >= cutoff }
      }
      AppLog.cache.debug(
        "hit age_s=\(Int(now.timeIntervalSince(cache.syncStartedAt))) entries=\(cache.merges.count)"
      )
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
    let cutoff = cacheCutoff(now)
    guard let cache = Cache.read(now: now, cutoff: cutoff) else { return nil }
    return Array(cache.merges.values)
  }

  private static func load() throws -> [Date] {
    let startedAt = Date()
    let cutoff = cacheCutoff(startedAt)
    var pages = 0
    var completed = false
    defer {
      if !completed { AppLog.github.debug("sync aborted pages=\(pages)") }
    }
    var viewer = try request(after: nil)
    pages += 1
    let viewerID = viewer.id
    guard !viewerID.isEmpty else { throw Failure.response }
    var cache = Cache(viewerID: viewerID, syncStartedAt: startedAt, cutoff: cutoff, merges: [:])
    var since = cutoff
    if let previous = Cache.read(now: startedAt, cutoff: cutoff) {
      if previous.viewerID == viewerID {
        cache.merges = previous.merges
        AppLog.cache.debug("reuse entries=\(cache.merges.count)")
        // Replay five minutes for clock skew and delayed updates, including boundary ties.
        since = max(cutoff, previous.syncStartedAt.addingTimeInterval(-300))
      } else {
        AppLog.cache.debug("rejected reason=viewer_mismatch")
      }
    }

    var cursors = Set<String>()
    pagination: while true {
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
      pages += 1
      guard viewer.id == viewerID else { throw Failure.response }
    }

    // Publish the watermark and results together, only after successful pagination.
    do {
      try cache.save()
      AppLog.cache.debug("write entries=\(cache.merges.count)")
    } catch {
      AppLog.cache.error("write failed entries=\(cache.merges.count)")
    }
    completed = true
    AppLog.github.debug("sync complete pages=\(pages) entries=\(cache.merges.count)")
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
    AppLog.github.debug("gh exit=\(process.terminationStatus)")
    guard process.terminationStatus == 0 else { throw Failure.request }

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let response = try? decoder.decode(Response.self, from: bytes),
      response.errors?.isEmpty != false
    else { throw Failure.response }
    return response.data.viewer
  }
}
