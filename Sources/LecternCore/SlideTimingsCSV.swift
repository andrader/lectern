import Foundation

/// CSV export of the per-slide timings (`<deck>.timings-YYYYMMDD-HHMMSS.csv` next to the PDF).
public enum SlideTimingsCSV {
    public struct Row: Equatable, Sendable {
        public let label: String
        /// 1-based physical page number of the slide's first page.
        public let firstPage: Int
        /// Number of pages in the logical slide.
        public let pages: Int
        public let seconds: TimeInterval
        public let visits: Int

        public init(label: String, firstPage: Int, pages: Int, seconds: TimeInterval, visits: Int) {
            self.label = label
            self.firstPage = firstPage
            self.pages = pages
            self.seconds = seconds
            self.visits = visits
        }
    }

    public static let header = "slide label,first page,pages,seconds,visits"

    /// Rows for every logical slide shown at least once, in deck order.
    public static func rows(
        from accumulator: SlideTimingAccumulator,
        at now: Date,
        map: OverlayMap,
        labels: PageLabelProvider
    ) -> [Row] {
        accumulator.entries(at: now).map { entry in
            let end = map.logicalSlideEnd(of: entry.slideStart)
            // A hidden first page is never shown: label and first page come from the first visible page.
            let shown = (entry.slideStart...max(entry.slideStart, end)).first { !map.isHidden($0) } ?? entry.slideStart
            return Row(
                label: labels.label(at: shown),
                firstPage: shown + 1,
                pages: max(1, end - entry.slideStart + 1),
                seconds: entry.seconds,
                visits: entry.visits
            )
        }
    }

    /// Header, one line per row, then `total,,<sum pages>,<sum seconds>,<sum visits>`. Lines end with `\n`.
    public static func render(_ rows: [Row]) -> String {
        var lines = [header]
        for row in rows {
            lines.append([
                quote(row.label), String(row.firstPage), String(row.pages), seconds(row.seconds), String(row.visits),
            ].joined(separator: ","))
        }
        let pages = rows.reduce(0) { $0 + $1.pages }
        // The total is the sum of the displayed (rounded) rows, so the file adds up.
        let tenths = rows.reduce(0) { $0 + Self.tenths($1.seconds) }
        let visits = rows.reduce(0) { $0 + $1.visits }
        lines.append("total,,\(pages),\(format(tenths: tenths)),\(visits)")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func tenths(_ value: TimeInterval) -> Int {
        guard value.isFinite, value > 0 else { return 0 }
        return Int((min(value, 1e12) * 10).rounded())
    }

    /// One decimal with a dot, built from integers so no locale can turn it into a comma.
    private static func format(tenths: Int) -> String { "\(tenths / 10).\(tenths % 10)" }

    /// Seconds with one decimal and a dot (also what the CSV rows show).
    public static func seconds(_ value: TimeInterval) -> String { format(tenths: tenths(value)) }

    /// RFC 4180: fields with a comma, quote, CR or LF are wrapped in quotes, with inner quotes doubled.
    public static func quote(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: - File names

    /// `<deck>.timings-YYYYMMDD-HHMMSS.csv` next to the PDF; on a name clash `-2`, `-3`... goes before `.csv`.
    public static func fileURL(
        forPDF pdf: URL,
        date: Date,
        timeZone: TimeZone = .current,
        exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func pad(_ value: Int?, _ width: Int) -> String {
            let text = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        let stamp = pad(c.year, 4) + pad(c.month, 2) + pad(c.day, 2) + "-" + pad(c.hour, 2) + pad(c.minute, 2) + pad(c.second, 2)
        let base = pdf.deletingPathExtension().lastPathComponent + ".timings-" + stamp
        let directory = pdf.deletingLastPathComponent()
        var candidate = directory.appendingPathComponent(base + ".csv")
        var n = 2
        while exists(candidate) {
            candidate = directory.appendingPathComponent("\(base)-\(n).csv")
            n += 1
        }
        return candidate
    }

    /// Writes the CSV next to `pdf` without overwriting anything. Returns the file written, or nil when `rows`
    /// is empty (nothing recorded, nothing written). Throws when the folder is not writable.
    /// Writing is opt-in: `--timings` for one run, or the stored "Record Slide Timings" menu choice.
    public static func shouldWrite(flag: Bool, storedDefault: Bool) -> Bool { flag || storedDefault }

    /// Nothing is written (and nil returned) when `enabled` is false.
    @discardableResult
    public static func write(
        rows: [Row],
        forPDF pdf: URL,
        date: Date,
        timeZone: TimeZone = .current,
        enabled: Bool = true
    ) throws -> URL? {
        guard enabled, !rows.isEmpty else { return nil }
        let data = Data(render(rows).utf8)
        // `.withoutOverwriting` makes a name taken between the check and the write an error, never a clobber.
        var lastError: Error?
        for _ in 0..<5 {
            let url = fileURL(forPDF: pdf, date: date, timeZone: timeZone)
            do {
                try data.write(to: url, options: .withoutOverwriting)
                return url
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                lastError = error
            }
        }
        throw lastError ?? CocoaError(.fileWriteUnknown)
    }
}
