import AppKit
import SwiftUI

struct Dashboard: View {
  @Binding var period: Period
  let dates: [Date]?
  let message: String
  let refresh: () -> Void

  var body: some View {
    VStack(spacing: 8) {
      Picker("Period", selection: $period) {
        ForEach(Period.allCases, id: \.self) { option in
          Text(option.title).tag(option)
        }
      }
      .labelsHidden()
      .pickerStyle(.segmented)

      if let dates {
        let counts = period.counts(dates)
        HStack(alignment: .firstTextBaseline, spacing: 7) {
          Text(counts.last ?? 0, format: .number)
            .font(.system(size: 28, weight: .semibold, design: .rounded))
            .monospacedDigit()
          Text(summary).foregroundStyle(.secondary)
          Spacer()
        }
        sparkline(counts)
        endpoints(counts.count)
      } else {
        Text(message.isEmpty ? "Loading…" : message)
          .multilineTextAlignment(.center)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }

      Divider()
      HStack {
        if dates != nil {
          Text(message)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .help(message)
        }
        Spacer(minLength: 0)
        Button(action: refresh) {
          Label("Refresh", systemImage: "arrow.clockwise")
        }
        .keyboardShortcut("r")
        Button("Quit") { NSApp.terminate(nil) }
          .keyboardShortcut("q")
      }
      .controlSize(.small)
    }
    .padding(16)
    .frame(width: 330, height: 240)
  }

  private var summary: String {
    switch period {
    case .day: "merged today"
    case .week: "merged this week"
    case .month: "merged this month"
    }
  }

  private func endpoints(_ count: Int) -> some View {
    let calendar = Calendar.current
    let now = Date.now
    let unit: Calendar.Component =
      switch period {
      case .day: .day
      case .week: .weekOfYear
      case .month: .month
      }
    let start = calendar.dateInterval(of: unit, for: now)?.start ?? now
    let first = calendar.date(byAdding: unit, value: 1 - count, to: start) ?? start
    let style =
      period == .month ? Date.FormatStyle().month().year() : Date.FormatStyle().month().day()
    return HStack {
      Text(first, format: style)
      Spacer()
      Text(start, format: style)
    }
    .font(.caption)
    .foregroundStyle(.secondary)
  }

  private func sparkline(_ counts: [Int]) -> some View {
    Canvas { context, size in
      guard !counts.isEmpty else { return }
      let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4)
      let scale = bounds.height / CGFloat(max(1, counts.max() ?? 0))
      let step = bounds.width / CGFloat(max(1, counts.count - 1))
      var line = Path()
      for (index, count) in counts.enumerated() {
        let point = CGPoint(
          x: bounds.minX + CGFloat(index) * step,
          y: bounds.maxY - CGFloat(count) * scale)
        if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
      }
      guard let end = line.currentPoint else { return }
      var area = line
      area.addLine(to: CGPoint(x: end.x, y: bounds.maxY))
      area.addLine(to: CGPoint(x: bounds.minX, y: bounds.maxY))
      area.closeSubpath()
      let accent = Color.accentColor
      context.fill(
        area,
        with: .linearGradient(
          Gradient(colors: [accent.opacity(0.24), accent.opacity(0.02)]),
          startPoint: CGPoint(x: 0, y: bounds.minY), endPoint: CGPoint(x: 0, y: bounds.maxY)))
      context.stroke(
        line, with: .color(accent),
        style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
      context.fill(
        Path(ellipseIn: CGRect(x: end.x - 3.5, y: end.y - 3.5, width: 7, height: 7)),
        with: .color(accent))
    }
    .accessibilityLabel("\(period.title) merges, oldest first")
    .accessibilityValue(counts.map { String($0) }.joined(separator: ", "))
  }
}
