import Foundation

public struct ReportTimelineSegment: Identifiable, Equatable {
    public let id: String
    public let kind: ActivityKind
    public let startedAt: Date
    public let endedAt: Date
    public var duration: TimeInterval { max(0, endedAt.timeIntervalSince(startedAt)) }

    public init(kind: ActivityKind, startedAt: Date, endedAt: Date) {
        self.kind = kind; self.startedAt = startedAt; self.endedAt = endedAt
        id = "\(kind.rawValue)-\(startedAt.timeIntervalSince1970)-\(endedAt.timeIntervalSince1970)"
    }
}

/// Converts raw camera classifications into Windows-style report colors.
/// Short away intervals under two seconds are omitted. Continuous away
/// intervals become blue only at their captured break threshold.
public enum ReportTimelineProjection {
    public static let minimumRedDuration: TimeInterval = 2
    public static let requiredBreakSettleDuration: TimeInterval = 10

    public static func segments(from report: DailyReport, defaultBreakThreshold: TimeInterval) -> [ReportTimelineSegment] {
        let ordered = report.segments.filter { $0.duration > 0 }.sorted { $0.startedAt < $1.startedAt }
        var output: [ReportTimelineSegment] = []
        var index = 0
        while index < ordered.count {
            let first = ordered[index]
            guard first.kind == .away || first.kind == .breakTime else {
                append(first.kind, first.startedAt, first.startedAt.addingTimeInterval(first.duration), to: &output)
                index += 1
                continue
            }

            let groupIsRequired = first.isRequiredBreak
            let groupStart = first.startedAt
            var groupEnd = groupStart.addingTimeInterval(first.duration)
            var threshold = first.breakThresholdSeconds ?? (groupIsRequired
                ? defaultBreakThreshold + requiredBreakSettleDuration : defaultBreakThreshold)
            index += 1
            while index < ordered.count {
                let next = ordered[index]
                let nextEnd = next.startedAt.addingTimeInterval(next.duration)
                let isAwayKind = next.kind == .away || next.kind == .breakTime
                guard isAwayKind, next.isRequiredBreak == groupIsRequired,
                      next.startedAt.timeIntervalSince(groupEnd) <= 0.5,
                      nextEnd >= groupEnd else { break }
                groupEnd = nextEnd
                threshold = max(threshold, next.breakThresholdSeconds ?? threshold)
                index += 1
            }

            let duration = groupEnd.timeIntervalSince(groupStart)
            guard duration >= minimumRedDuration else { continue }
            let colorKind: ActivityKind = duration >= max(1, threshold) ? .breakTime : .away
            append(colorKind, groupStart, groupEnd, to: &output)
        }
        return output.sorted { $0.startedAt < $1.startedAt }
    }

    private static func append(_ kind: ActivityKind, _ start: Date, _ end: Date,
                               to output: inout [ReportTimelineSegment]) {
        guard end > start else { return }
        if let last = output.last, last.kind == kind,
           abs(start.timeIntervalSince(last.endedAt)) <= 0.5 {
            output[output.count - 1] = ReportTimelineSegment(kind: kind, startedAt: last.startedAt, endedAt: end)
        } else {
            output.append(ReportTimelineSegment(kind: kind, startedAt: start, endedAt: end))
        }
    }
}

public enum DailyReportSearch {
    public static func filter(_ reports: [DailyReport], query: String, locale: Locale = .current) -> [DailyReport] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: locale)
        guard !needle.isEmpty else { return reports }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .long
        return reports.filter { report in
            let date = Self.date(from: report.day, timeZone: .current)
            let localized = date.map { formatter.string(from: $0) } ?? ""
            let searchable = [report.day, localized].joined(separator: " ")
            return searchable.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: locale).contains(needle)
        }
    }

    public static func date(from key: String, timeZone: TimeZone = .current) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: key)
    }
}

public enum ReportExportFilename {
    /// Keep file-export defaults as a single portable basename even when an
    /// old imported report has malformed date text.
    public static func safeBasename(_ value: String) -> String {
        let characters = value.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" {
                return Character(scalar)
            }
            return "-"
        }
        let collapsed = String(characters).replacingOccurrences(of: "--+", with: "-", options: .regularExpression)
        let safe = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        return safe.isEmpty ? "ScreenPrecise-report" : safe
    }
}

/// Builds safe, self-contained HTML reports for export to a user-selected location.
public enum HTMLReportRenderer {
    public static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    public static func render(reports: [DailyReport], reportName: String = "", breakThreshold: TimeInterval,
                              generatedAt: Date = .now, calendar: Calendar = .current) -> String {
        let safeName = escape(reportName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "ScreenPrecise" : reportName)
        let rows = reports.sorted { $0.day > $1.day }.map {
            render(report: $0, breakThreshold: breakThreshold, calendar: calendar)
        }.joined(separator: "\n")
        let generated = escape(generatedAt.formatted(date: .long, time: .shortened))
        return """
        <!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>\(safeName) reports</title><style>\(styles)</style></head><body><main><h1>\(safeName) reports</h1><p class="muted">Generated \(generated). Camera frames are not included in this report.</p>\(rows.isEmpty ? "<p>No report data is available for this period.</p>" : rows)</main></body></html>
        """
    }

    private static func render(report: DailyReport, breakThreshold: TimeInterval, calendar: Calendar) -> String {
        let segments = ReportTimelineProjection.segments(from: report, defaultBreakThreshold: breakThreshold)
        let totals = ActivityKind.allCases.map { kind in
            (kind, segments.filter { $0.kind == kind }.reduce(0) { $0 + $1.duration })
        }
        let dateText = escape(report.day)
        let totalText = totals.map { "<span class=\"metric\">\(escape($0.0.title)): \(escape(DurationText.string($0.1)))</span>" }.joined()
        let hourPages = makeHourPages(segments: segments, reportDay: report.day, calendar: calendar)
        let segmentRows = segments.map { segment in
            "<li><b>\(escape(segment.kind.title))</b> · \(escape(segment.startedAt.formatted(date: .omitted, time: .shortened)))–\(escape(segment.endedAt.formatted(date: .omitted, time: .shortened))) · \(escape(DurationText.string(segment.duration)))</li>"
        }.joined()
        let breaks = report.breaksCompleted
        let strikes = report.strikes
        return """
        <article><h2>\(dateText)</h2><p class="metrics">\(totalText)<span class="metric">Completed breaks: \(breaks)</span><span class="metric">Peeks during breaks: \(strikes)</span></p><div class="hours" aria-label="Hourly activity timeline">\(hourPages)</div><h3>Activity details</h3><ul>\(segmentRows.isEmpty ? "<li>No activity was recorded.</li>" : segmentRows)</ul></article>
        """
    }

    private static func makeHourPages(segments: [ReportTimelineSegment], reportDay: String,
                                      calendar: Calendar) -> String {
        guard let date = DailyReportSearch.date(from: reportDay, timeZone: calendar.timeZone),
              let day = calendar.dateInterval(of: .day, for: date) else { return "" }
        let daySegments = segments.filter { $0.endedAt > day.start && $0.startedAt < day.end }
        guard let first = daySegments.first, let last = daySegments.last else { return "<p class=\"muted\">No timeline segments.</p>" }
        let firstHour = calendar.dateInterval(of: .hour, for: first.startedAt)?.start ?? first.startedAt
        let lastHour = calendar.dateInterval(of: .hour, for: last.endedAt.addingTimeInterval(-0.001))?.start ?? last.startedAt
        var cursor = firstHour
        var pages: [String] = []
        let colors: [ActivityKind: String] = [.screen: "#2e9e5b", .away: "#d64541", .breakTime: "#2f7ed8", .untracked: "#9aa5b1"]
        let formatter = DateFormatter(); formatter.dateFormat = "h:mm a"; formatter.locale = .current; formatter.timeZone = calendar.timeZone
        while cursor <= lastHour && pages.count < 48 {
            let end = calendar.date(byAdding: .hour, value: 1, to: cursor)
                ?? cursor.addingTimeInterval(3600)
            let hourDuration = max(1, end.timeIntervalSince(cursor))
            let bars = daySegments.compactMap { segment -> String? in
                let start = max(segment.startedAt, cursor), finish = min(segment.endedAt, end)
                guard finish > start else { return nil }
                let left = max(0, min(100, start.timeIntervalSince(cursor) / hourDuration * 100))
                let width = max(0, min(100 - left, finish.timeIntervalSince(start) / hourDuration * 100))
                let label = "\(segment.kind.title), \(formatter.string(from: start)) to \(formatter.string(from: finish)), \(DurationText.string(finish.timeIntervalSince(start)))"
                return "<span class=\"bar\" role=\"img\" aria-label=\"\(escape(label))\" title=\"\(escape(label))\" style=\"left:\(left)%;width:\(width)%;background:\(colors[segment.kind] ?? "#9aa5b1")\"></span>"
            }.joined()
            let label = escape(formatter.string(from: cursor))
            let halfTime = calendar.date(byAdding: .minute, value: 30, to: cursor)
                ?? cursor.addingTimeInterval(1800)
            let half = escape(formatter.string(from: halfTime))
            pages.append("<section class=\"hour\"><b>\(label)</b><span class=\"half\">\(half)</span><div class=\"track\">\(bars)</div></section>")
            cursor = end
        }
        return pages.joined()
    }

    private static let styles = "body{font:16px -apple-system,BlinkMacSystemFont,sans-serif;background:#f4f7fb;color:#172b4d;margin:0;padding:20px}main{max-width:900px;margin:auto}article{background:white;border-radius:14px;padding:18px;margin:18px 0;box-shadow:0 2px 10px #172b4d12}h1,h2,h3{margin:0 0 10px}.muted{color:#62748a}.metrics{display:flex;flex-wrap:wrap;gap:8px}.metric{background:#f4f7fb;padding:6px 9px;border-radius:8px}.hours{display:flex;gap:10px;overflow-x:auto;padding:12px 0;scroll-snap-type:x mandatory}.hour{position:relative;flex:0 0 min(100%,520px);scroll-snap-align:start;padding-top:25px}.half{position:absolute;left:50%;top:0;color:#62748a;font-size:12px}.track{height:24px;position:relative;background:#eef2f6;border-radius:5px}.bar{position:absolute;top:0;height:100%;min-width:2px;border-right:1px solid white}li{margin:5px 0}"
}
