import AppKit
import SwiftUI

struct Dashboard: View {
  @Binding var period: Period
  let settings: AppSettings
  let issue: SettingsError?
  let dates: [Date]?
  let message: String
  let now: Date
  let updated: Date?
  @State private var hover: Double?
  let refresh: () -> Void
  let openSettings: () -> Void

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
        let series = Velocity(period, dates: dates, now: now, settings: settings)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(series.total, format: .number)
            .font(.system(size: 28, weight: .semibold, design: .rounded))
            .monospacedDigit()
          Text(summary).foregroundStyle(.secondary)
          Spacer(minLength: 0)
          Text("\(series.change) vs prior \(period.title.lowercased())")
            .font(.caption)
            .help("\(series.previous) merged by the same local cutoff last period")
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        sparkline(series)
        HStack {
          if let hover, let bucket = series.selection(hover) {
            Text(detail(bucket))
          } else {
            Text(axis(series.start))
            Spacer()
            Text(axis(series.end))
          }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
      } else {
        Text(message.isEmpty ? "Loading…" : message)
          .multilineTextAlignment(.center)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }

      if let updated {
        Text("Updated \(updated.formatted(date: .abbreviated, time: .standard))")
          .font(.caption).foregroundStyle(.secondary)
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
        Button(action: openSettings) {
          Image(systemName: "gearshape")
          if issue != nil { Image(systemName: "exclamationmark.triangle") }
        }
        .accessibilityLabel("Settings")
        .help(issue?.localizedDescription ?? "Settings")
        Button("Quit") { NSApp.terminate(nil) }
          .keyboardShortcut("q")
      }
      .controlSize(.small)
    }
    .padding(16)
    .frame(width: 350, height: 260)
  }

  private var summary: String {
    switch period {
    case .day: "merged today"
    case .week: "merged this week"
    case .month: "merged this month"
    }
  }

  private func axis(_ date: Date) -> String {
    period == .day
      ? date.formatted(date: .omitted, time: .shortened)
      : date.formatted(.dateTime.month().day())
  }

  private func detail(_ bucket: Velocity.Bucket) -> String {
    let label: String
    if period == .day {
      label = "\(axis(bucket.start))–\(axis(bucket.end))"
    } else if period == .week, settings.week.bucketHours < 24 {
      let times = bucket.start.formatted(date: .omitted, time: .shortened)
        + "–" + bucket.end.formatted(date: .omitted, time: .shortened)
      label = "\(axis(bucket.start)) \(times)"
    } else if period == .month, settings.month.bucketDays > 1 {
      let last = max(bucket.start, bucket.end.addingTimeInterval(-1))
      label = "\(axis(bucket.start))–\(axis(last))"
    } else {
      label = axis(bucket.start)
    }
    return "\(label) · \(bucket.count) merged · \(bucket.total) total"
  }

  private func sparkline(_ series: Velocity) -> some View {
    GeometryReader { geometry in
      Canvas { context, size in
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 5, dy: 5)
        let scale = bounds.height / CGFloat(max(1, series.total))
        var line = Path()
        line.move(to: CGPoint(x: bounds.minX, y: bounds.maxY))
        for bucket in series.buckets {
          line.addLine(
            to: CGPoint(
              x: bounds.minX + series.fraction(bucket.end) * bounds.width,
              y: bounds.maxY - CGFloat(bucket.total) * scale))
        }
        guard let end = line.currentPoint else { return }
        var guide = Path()
        guide.move(to: CGPoint(x: end.x, y: bounds.minY))
        guide.addLine(to: CGPoint(x: end.x, y: bounds.maxY))
        context.stroke(guide, with: .color(.secondary), style: StrokeStyle(dash: [3, 3]))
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
      .contentShape(Rectangle())
      .onContinuousHover { phase in
        if case .active(let point) = phase {
          hover = (point.x - 5) / max(1, geometry.size.width - 10)
        } else {
          hover = nil
        }
      }
    }
    .accessibilityLabel("\(period.title) cumulative merges")
    .accessibilityValue(series.buckets.map(detail).joined(separator: ", "))
  }
}

struct SettingsPanel: View {
  @Binding var settings: AppSettings
  let issue: SettingsError?
  let reveal: () -> Void
  let done: () -> Void

  var body: some View {
    VStack(spacing: 8) {
      HStack {
        Text("Settings").font(.headline)
        Spacer()
        Picker("Auto refresh", selection: $settings.refreshSeconds) {
          ForEach(RefreshInterval.allCases, id: \.rawValue) { interval in
            Text(interval.title).tag(interval.rawValue)
          }
        }
        .fixedSize()
      }
      Divider()
      Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
        GridRow {
          Color.clear.frame(width: 1, height: 1)
          Text("Starts at")
          Text("Bucket size")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        GridRow {
          Text("Day")
          Picker("Day start", selection: $settings.day.startHour) {
            ForEach(0..<24, id: \.self) { hour in
              Text(String(format: "%02d:00", hour)).tag(hour)
            }
          }
          Picker("Day bucket size", selection: $settings.day.bucketMinutes) {
            ForEach(DayBucket.allCases, id: \.rawValue) { bucket in
              Text(bucket.title).tag(bucket.rawValue)
            }
          }
        }
        GridRow {
          Text("Week")
          Picker("Week start", selection: $settings.week.startWeekday) {
            ForEach(1...7, id: \.self) { day in
              Text(Calendar.current.weekdaySymbols[day - 1]).tag(day)
            }
          }
          Picker("Week bucket size", selection: $settings.week.bucketHours) {
            ForEach(WeekBucket.allCases, id: \.rawValue) { bucket in
              Text(bucket.title).tag(bucket.rawValue)
            }
          }
        }
        GridRow {
          Text("Month")
          Picker("Month start", selection: $settings.month.startDay) {
            ForEach(1...28, id: \.self) { day in Text("Day \(day)").tag(day) }
          }
          Picker("Month bucket size", selection: $settings.month.bucketDays) {
            ForEach(MonthBucket.allCases, id: \.rawValue) { bucket in
              Text(bucket.title).tag(bucket.rawValue)
            }
          }
        }
      }
      .labelsHidden()
      if let issue {
        Text("Not saved. \(issue.localizedDescription)")
          .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
      Divider()
      HStack {
        Button("Reveal settings.json", action: reveal)
        Spacer()
        Button("Done", action: done).keyboardShortcut(.defaultAction)
      }
    }
    .controlSize(.small)
    .pickerStyle(.menu)
    .padding(16)
    .frame(width: 350, height: 260)
  }
}
