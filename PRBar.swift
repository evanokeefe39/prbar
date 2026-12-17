import AppKit
import ServiceManagement
import SwiftUI

@MainActor
private final class DashboardState: ObservableObject {
  @Published var period = Period.day
  @Published var dates: [Date]?
  @Published var message = "Loading…"
  @Published var day = Calendar.current.startOfDay(for: Date())
}

private struct Panel: View {
  @ObservedObject var state: DashboardState
  let refresh: () -> Void

  var body: some View {
    Dashboard(period: $state.period, dates: state.dates, message: state.message, refresh: refresh)
      .id(state.day)
  }
}

@main
@MainActor
final class PRBar: NSObject, NSApplicationDelegate {
  private let state = DashboardState()
  private let popover = NSPopover()
  private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private var loading = false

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
    guard let button = item.button else { fatalError("Missing menu button") }
    button.image = NSImage(
      systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Merged pull requests")
    button.imagePosition = .imageLeading
    button.target = self
    button.action = #selector(toggle)
    state.dates = GitHub.cachedDates()
    popover.behavior = .transient
    popover.contentViewController = NSHostingController(
      rootView: Panel(state: state) { [weak self] in
        self?.refresh()
      })
    popover.contentSize = NSSize(width: 330, height: 240)
    refresh()
    Timer.scheduledTimer(
      timeInterval: 600, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
  }

  private func updateButton() {
    let day = Calendar.current.startOfDay(for: Date())
    if day != state.day { state.day = day }
    let today = state.dates.flatMap { Period.day.counts($0).last }
    item.button?.title = " " + (today.map(String.init) ?? (loading ? "…" : "!"))
    item.button?.toolTip = state.message.isEmpty ? "Pull requests merged today" : state.message
  }

  @objc private func toggle() {
    updateButton()
    if popover.isShown {
      popover.performClose(nil)
    } else if let button = item.button {
      popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
  }

  @objc private func refresh() {
    guard !loading else { return }
    loading = true
    state.message = "Loading…"
    updateButton()
    Task {
      do {
        state.dates = try await GitHub.fetch()
        state.message = ""
      } catch {
        state.message = error.localizedDescription
      }
      loading = false
      updateButton()
      #if DEBUG
        if CommandLine.arguments.contains("--smoke") { await smoke() }
      #endif
    }
  }

  #if DEBUG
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
          print("\(period.title): \(period.counts(dates))")
          try await Task.sleep(for: .milliseconds(500))
          guard popover.isShown, let view = popover.contentViewController?.view.window?.contentView
          else {
            throw CocoaError(.fileWriteUnknown)
          }
          try capture(button, "status-\(period).png")
          try capture(view, "popover-\(period).png")
        }
      } catch {
        print("Smoke capture failed: \(error)")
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
