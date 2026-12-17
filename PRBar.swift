import AppKit
import ServiceManagement
import SwiftUI

@MainActor
private final class DashboardState: ObservableObject {
  @Published var period = Period.day
  @Published var settings = AppSettings.standard
  @Published var issue: SettingsError?
  @Published var showingSettings = false
  @Published var dates: [Date]?
  @Published var message = "Loading…"
  @Published var now = Date()
  @Published var updated: Date?
}

private struct Panel: View {
  @ObservedObject var state: DashboardState
  let apply: (AppSettings) -> Void
  let refresh: () -> Void
  let openSettings: () -> Void
  let closeSettings: () -> Void
  let reveal: () -> Void

  var body: some View {
    Group {
      if state.showingSettings {
        SettingsPanel(
          settings: Binding(get: { state.settings }, set: apply),
          issue: state.issue,
          reveal: reveal,
          done: closeSettings)
      } else {
        Dashboard(
          period: $state.period, settings: state.settings, issue: state.issue, dates: state.dates,
          message: state.message, now: state.now, updated: state.updated,
          refresh: refresh, openSettings: openSettings)
      }
    }
  }
}

@main
@MainActor
final class PRBar: NSObject, NSApplicationDelegate, NSPopoverDelegate {
  private var outsideClickMonitor: Any?
  private var closingPopover = false
  private let state = DashboardState()
  private var store = SettingsStore()
  private let popover = NSPopover()
  private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private var loading = false
  private var timer: Timer?
  private var lastStart: ContinuousClock.Instant?
  #if DEBUG
    private static let smokeFlag = CommandLine.arguments.contains("--smoke")
    private static let settingsSmokeFlag = CommandLine.arguments.contains("--settings-smoke")
  #endif

  static func main() {
    if CommandLine.arguments.dropFirst().elementsEqual(["--register-login"]) {
      registerLogin()
      return
    }
    let app = NSApplication.shared
    let delegate = PRBar()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
  }

  private static func registerLogin() {
    guard Bundle.main.bundleURL.pathExtension == "app" else {
      print("Run --register-login from the signed PRBar.app bundle.")
      exit(EXIT_FAILURE)
    }
    let service = SMAppService.mainApp
    do {
      if service.status == .notRegistered { try service.register() }
    } catch {
      print(
        "Login registration failed: \(error.localizedDescription) (status \(service.status.rawValue))"
      )
      exit(EXIT_FAILURE)
    }
    switch service.status {
    case .enabled: print("Open at Login: enabled")
    case .requiresApproval:
      print(
        "Open at Login: requires approval in System Settings > General > Login Items & Extensions")
    case .notRegistered, .notFound:
      print("Open at Login: not registered or app not found")
      exit(EXIT_FAILURE)
    @unknown default:
      print("Open at Login: unknown status \(service.status.rawValue)")
      exit(EXIT_FAILURE)
    }
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    AppLog.app.debug("startup")
    #if DEBUG
      if Self.settingsSmokeFlag {
        let directory = FileManager.default.temporaryDirectory
          .appendingPathComponent(UUID().uuidString, isDirectory: true)
        store = SettingsStore(fileURL: directory.appendingPathComponent("settings.json"), defaults: nil)
      }
    #endif
    loadSettings()
    guard let button = item.button else { fatalError("Missing menu button") }
    button.image = NSImage(
      systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Merged pull requests")
    button.image?.isTemplate = true
    button.imagePosition = .imageLeading
    button.target = self
    button.action = #selector(toggle)
    popover.behavior = .applicationDefined
    popover.animates = false
    popover.delegate = self
    popover.contentViewController = NSHostingController(rootView: panel())
    popover.contentSize = NSSize(width: 350, height: 260)
    let clock = Timer(
      fireAt: Calendar.current.dateInterval(of: .minute, for: Date())!.end,
      interval: 60, target: self, selector: #selector(clockChanged(_:)), userInfo: nil,
      repeats: true)
    RunLoop.main.add(clock, forMode: .common)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(clockChanged(_:)), name: NSWorkspace.didWakeNotification,
      object: nil)
    schedule(state.settings.refreshInterval)
    #if DEBUG
      if Self.settingsSmokeFlag {
        Task { await settingsSmoke() }
        return
      }
      if Self.smokeFlag { smokeSchedule() }
    #endif
    state.dates = GitHub.cachedDates()
    refresh(.launch)
  }

  private func panel() -> Panel {
    Panel(
      state: state,
      apply: { [weak self] in self?.apply($0) },
      refresh: { [weak self] in self?.refresh() },
      openSettings: { [weak self] in self?.openSettings() },
      closeSettings: { [weak self] in self?.closeSettings() },
      reveal: { [weak self] in self?.revealSettings() })
  }

  private func loadSettings() {
    let result = store.load()
    state.settings = result.settings
    state.issue = result.issue
    if result.issue != nil { AppLog.app.error("settings load failed") }
  }

  private func apply(_ settings: AppSettings) {
    guard settings != state.settings else { return }
    if settings.refreshSeconds != state.settings.refreshSeconds {
      schedule(settings.refreshInterval)
    }
    state.settings = settings
    do {
      try store.save(settings)
      state.issue = nil
    } catch {
      AppLog.app.error("settings save failed")
      state.issue = error as? SettingsError ?? .writeFailed
    }
    updateButton()
  }

  private func openSettings() {
    state.showingSettings = true
  }

  private func closeSettings() {
    state.showingSettings = false
    updateButton()
  }

  private func revealSettings() {
    let url = store.fileURL
    if FileManager.default.fileExists(atPath: url.path) {
      NSWorkspace.shared.activateFileViewerSelecting([url])
    } else {
      NSWorkspace.shared.open(url.deletingLastPathComponent())
    }
  }

  private func schedule(_ interval: RefreshInterval) {
    AppLog.refresh.debug("scheduled interval_s=\(interval.rawValue)")
    timer?.invalidate()
    timer = Timer.scheduledTimer(
      timeInterval: TimeInterval(interval.rawValue), target: self, selector: #selector(tick),
      userInfo: nil, repeats: true)
  }

  @objc private func tick() {
    #if DEBUG
      if Self.settingsSmokeFlag { return }
    #endif
    refresh(.timer)
  }

  @objc private func clockChanged(_ sender: Any) {
    updateButton()
  }

  private func updateButton() {
    let now = Date()
    state.now = now
    let start = state.settings.start(of: .day, at: now, calendar: .current)
    let today = state.dates.map { $0.count(where: { $0 >= start && $0 <= now }) }
    item.button?.title = " " + (today.map(String.init) ?? (loading ? "…" : "!"))
    item.button?.toolTip = state.message.isEmpty ? "Pull requests merged today" : state.message
  }

  @objc private func toggle() {
    updateButton()
    if popover.isShown {
      dismissPopover(reason: "toggle")
    } else if let button = item.button {
      tracePopover("before")
      NSApp.activate()
      popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
      tracePopover("showReturned")
    }
  }

  @objc private func popoverLostFocus(_ notification: Notification) {
    if notification.name == NSWindow.didResignKeyNotification {
      // A picker menu can temporarily take focus while the app remains active.
      guard !NSApp.isActive else { return }
      dismissPopover(reason: "resign_key")
    } else {
      dismissPopover(reason: "resign_active")
    }
  }

  private func dismissPopover(reason: String) {
    guard popover.isShown, !closingPopover else { return }
    closingPopover = true
    AppLog.app.debug("popover closing reason=\(reason)")
    popover.close()
  }

  private func tracePopover(_ phase: String) {
    AppLog.app.debug(
      "popover phase=\(phase) active=\(NSApp.isActive)"
        + " key=\(popover.contentViewController?.view.window?.isKeyWindow == true)"
        + " app=\(NSApp.effectiveAppearance.name.rawValue)"
        + " status=\(item.button?.effectiveAppearance.name.rawValue ?? "unavailable")"
        + " content=\(popover.contentViewController?.view.effectiveAppearance.name.rawValue ?? "unavailable")"
        + " isTemplate=\(item.button?.image?.isTemplate == true)")
  }

  func popoverWillShow(_ notification: Notification) {
    tracePopover("willShow")
  }

  func popoverDidShow(_ notification: Notification) {
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(popoverLostFocus(_:)),
      name: NSApplication.willResignActiveNotification, object: NSApp)
    if let window = popover.contentViewController?.view.window {
      center.addObserver(
        self, selector: #selector(popoverLostFocus(_:)),
        name: NSWindow.didResignKeyNotification, object: window)
      window.makeKeyAndOrderFront(nil)
    }
    tracePopover("didShow")
    DispatchQueue.main.async { [weak self] in self?.tracePopover("nextTurn") }
    // Global monitors only see other applications' events, not our controls or menus.
    outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self] _ in
      self?.dismissPopover(reason: "outside_click")
    }
  }

  func popoverDidClose(_ notification: Notification) {
    let center = NotificationCenter.default
    center.removeObserver(self, name: NSApplication.willResignActiveNotification, object: NSApp)
    center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
    outsideClickMonitor = nil
    closingPopover = false
    state.showingSettings = false
    AppLog.app.debug("popover closed")
  }

  private enum Trigger: String { case launch, manual, timer }

  private func refresh(_ trigger: Trigger = .manual) {
    guard !loading else {
      AppLog.refresh.debug("skip trigger=\(trigger.rawValue) reason=in_flight")
      return
    }
    let now = ContinuousClock.now
    if let lastStart, now < lastStart + .seconds(5) {
      AppLog.refresh.debug("skip trigger=\(trigger.rawValue) reason=cooldown")
      if trigger == .timer {
        let remaining = now.duration(to: lastStart + .seconds(5))
        timer?.fireDate = Date(timeIntervalSinceNow: remaining / .seconds(1))
      }
      return
    }
    AppLog.refresh.debug("start trigger=\(trigger.rawValue)")
    lastStart = now
    // Anchor the next tick to the actual start, not the previous tick's nominal deadline.
    if let timer { timer.fireDate = Date(timeIntervalSinceNow: timer.timeInterval) }
    loading = true
    state.message = "Loading…"
    updateButton()
    Task {
      do {
        state.dates = try await GitHub.fetch()
        state.updated = Date()
        state.message = ""
      } catch {
        state.message = error.localizedDescription
      }
      let elapsed = Int(now.duration(to: .now) / .milliseconds(1))
      AppLog.refresh.debug("finish trigger=\(trigger.rawValue) elapsed_ms=\(elapsed)")
      loading = false
      updateButton()
      #if DEBUG
        if Self.smokeFlag { await smoke() }
      #endif
    }
  }

  #if DEBUG
    private func settingsSmoke() async {
      defer {
        try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent())
        NSApp.terminate(nil)
      }
      guard let button = item.button, state.issue == nil, state.settings == .standard else {
        fatalError("Settings smoke failed: isolated launch")
      }
      smokeSchedule()
      state.message = ""
      state.dates = [Date().addingTimeInterval(-3600), Date().addingTimeInterval(-600)]
      updateButton()
      do {
        // The status item needs a layout pass before it can anchor a popover.
        try await Task.sleep(for: .milliseconds(250))
        button.performClick(nil)
        try await Task.sleep(for: .milliseconds(250))
        guard popover.isShown else { fatalError("Settings smoke failed: popover did not open") }
        openSettings()
        var edited = state.settings
        edited.day.startHour = 0
        edited.day.bucketMinutes = 15
        edited.week.startWeekday = 2
        edited.week.bucketHours = 6
        edited.month.startDay = 15
        edited.month.bucketDays = 7
        edited.refreshSeconds = 5
        apply(edited)
        try await Task.sleep(for: .milliseconds(500))
        guard state.issue == nil, store.load().settings == edited, timer?.timeInterval == 5,
          state.showingSettings, popover.isShown, NSApp.isActive,
          let view = popover.contentViewController?.view.window?.contentView
        else { fatalError("Settings smoke failed: settings panel or save") }
        try capture(view, "popover-settings.png")
        closeSettings()
        try await Task.sleep(for: .milliseconds(500))
        guard popover.isShown, !state.showingSettings, state.period == .day,
          let chart = popover.contentViewController?.view.window?.contentView
        else { fatalError("Settings smoke failed: return to chart") }
        try capture(chart, "popover-chart.png")
        print("Captured settings and returned to chart")
      } catch {
        fatalError("Settings smoke failed: capture or popover interaction")
      }
    }

    private func smokeSchedule() {
      let initial = state.settings.refreshInterval
      for candidate in [initial, .fiveSeconds, .tenMinutes, .thirtySeconds] {
        let previous = timer
        schedule(candidate)
        guard let timer, timer.isValid, previous?.isValid == false,
          timer.timeInterval == TimeInterval(candidate.rawValue)
        else { fatalError("Smoke failed: refresh schedule") }
        print("Scheduled refresh: \(Int(timer.timeInterval))s")
      }
      schedule(initial)
      lastStart = .now
      refresh()
      precondition(!loading, "Smoke failed: manual refresh bypassed cooldown")
      lastStart = nil
      print("Manual refresh blocked within 5s")
    }

    private func smoke() async {
      defer { NSApp.terminate(nil) }
      guard let dates = state.dates, let button = item.button else {
        print("Smoke failed: \(state.message)")
        return
      }
      popover.animates = false
      button.performClick(nil)
      do {
        for period in Period.allCases {
          state.period = period
          print(
            "\(period.title): "
              + "\(Velocity(period, dates: dates, now: state.now, settings: state.settings).buckets.map(\.total))"
          )
          try await Task.sleep(for: .milliseconds(500))
          guard popover.isShown, let view = popover.contentViewController?.view.window?.contentView
          else {
            throw CocoaError(.fileWriteUnknown)
          }
          try capture(button, "status-\(period).png")
          try capture(view, "popover-\(period).png")
        }
        guard NSApp.isActive, popover.isShown else { fatalError("Smoke failed: activation") }
        NSApp.deactivate()
        try await Task.sleep(for: .milliseconds(500))
        guard !popover.isShown, outsideClickMonitor == nil else {
          fatalError("Smoke failed: dismiss on deactivation")
        }
        button.performClick(nil)
        try await Task.sleep(for: .milliseconds(500))
        guard popover.isShown else { fatalError("Smoke failed: reopen") }
        button.performClick(nil)
        guard !popover.isShown else { fatalError("Smoke failed: status toggle") }
        print("Popover dismissed, reopened and toggled closed")
      } catch {
        fatalError("Smoke failed: capture or popover interaction")
      }
    }

    private func capture(_ view: NSView, _ name: String) throws {
      view.layoutSubtreeIfNeeded()
      view.displayIfNeeded()
      guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        throw CocoaError(.fileWriteUnknown)
      }
      view.cacheDisplay(in: view.bounds, to: bitmap)
      guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
      }
      try png.write(to: URL(fileURLWithPath: name), options: .atomic)
    }
  #endif
}
