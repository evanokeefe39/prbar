import AppKit
import ServiceManagement
import SwiftUI

@MainActor
private final class DashboardState: ObservableObject {
  @Published var period = Period.day
  @Published var interval =
    RefreshInterval(
      rawValue: UserDefaults.standard.integer(forKey: "refreshSeconds")) ?? .thirtySeconds
  @Published var dates: [Date]?
  @Published var message = "Loading…"
  @Published var now = Date()
  @Published var updated: Date?
}

private struct Panel: View {
  @ObservedObject var state: DashboardState
  let selectInterval: (RefreshInterval) -> Void
  let refresh: () -> Void

  var body: some View {
    Dashboard(
      period: $state.period, interval: Binding(get: { state.interval }, set: selectInterval),
      dates: state.dates, message: state.message, now: state.now, updated: state.updated,
      refresh: refresh)
  }
}

@main
@MainActor
final class PRBar: NSObject, NSApplicationDelegate, NSPopoverDelegate {
  private var outsideClickMonitor: Any?
  private var closingPopover = false
  private let state = DashboardState()
  private let popover = NSPopover()
  private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private var loading = false
  private var timer: Timer?
  private var lastStart: ContinuousClock.Instant?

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
    guard let button = item.button else { fatalError("Missing menu button") }
    button.image = NSImage(
      systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Merged pull requests")
    button.image?.isTemplate = true
    button.imagePosition = .imageLeading
    button.target = self
    button.action = #selector(toggle)
    state.dates = GitHub.cachedDates()
    popover.behavior = .applicationDefined
    popover.animates = false
    popover.delegate = self
    popover.contentViewController = NSHostingController(
      rootView: Panel(
        state: state,
        selectInterval: { [weak self] interval in
          UserDefaults.standard.set(interval.rawValue, forKey: "refreshSeconds")
          self?.schedule(interval)
        },
        refresh: { [weak self] in self?.refresh() }))
    popover.contentSize = NSSize(width: 350, height: 260)
    let clock = Timer(
      fireAt: Calendar.current.dateInterval(of: .minute, for: Date())!.end,
      interval: 60, target: self, selector: #selector(clockChanged(_:)), userInfo: nil,
      repeats: true)
    RunLoop.main.add(clock, forMode: .common)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(clockChanged(_:)), name: NSWorkspace.didWakeNotification,
      object: nil)
    schedule(state.interval)
    #if DEBUG
      if CommandLine.arguments.contains("--smoke") { smokeSchedule() }
    #endif
    refresh(.launch)
  }

  private func schedule(_ interval: RefreshInterval) {
    AppLog.refresh.debug("scheduled interval_s=\(interval.rawValue)")
    timer?.invalidate()
    state.interval = interval
    timer = Timer.scheduledTimer(
      timeInterval: TimeInterval(interval.rawValue), target: self, selector: #selector(tick),
      userInfo: nil, repeats: true)
  }

  @objc private func tick() {
    refresh(.timer)
  }

  @objc private func clockChanged(_ sender: Any) {
    updateButton()
  }

  private func updateButton() {
    let now = Date()
    state.now = now
    let start = Period.day.start(at: now, in: .current)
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
        if CommandLine.arguments.contains("--smoke") { await smoke() }
      #endif
    }
  }

  #if DEBUG
    private func smokeSchedule() {
      let initial = state.interval
      for interval in [initial, .fiveSeconds, .tenMinutes, .thirtySeconds] {
        let previous = timer
        schedule(interval)
        guard let timer, timer.isValid, previous?.isValid == false,
          timer.timeInterval == TimeInterval(interval.rawValue)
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
            "\(period.title): \(Velocity(period, dates: dates, now: state.now).buckets.map(\.total))"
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
