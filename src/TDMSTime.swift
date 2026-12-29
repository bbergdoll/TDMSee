import Foundation

/// The time zone timestamps are shown in. TDMS stores them in UTC and has no field for
/// the zone they were recorded in, so these are the only two a file can offer.
enum TDMSTimeZone: String, CaseIterable, Sendable {
    case utc
    /// This device's time zone.
    case local

    static let settingKey = "tdms.timeZone"

    /// The zone chosen in the app, for code outside a view.
    static var chosen: TDMSTimeZone {
        UserDefaults.standard.string(forKey: settingKey).flatMap(TDMSTimeZone.init) ?? .utc
    }

    var label: String {
        switch self {
        case .utc:   return "UTC"
        case .local: return "Local Time"
        }
    }

    /// For the toolbar, where space is short.
    var shortLabel: String {
        switch self {
        case .utc:   return "UTC"
        case .local: return "Local"
        }
    }
}

/// A TDMS timestamp: seconds since 1904-01-01 UTC plus a 2^-64 fraction.
struct TDMSTimestamp: Hashable, Sendable {
    let seconds: Int64
    let fraction: UInt64

    /// Seconds since the Unix epoch.
    var unixSeconds: Double {
        Double(seconds) + Double(fraction) * 0x1p-64 - TDMSFormat.epochOffset
    }

    /// LabVIEW writes a time nobody set as zero, the 1904 epoch.
    var isUnset: Bool { seconds == 0 && fraction == 0 }

    /// Seconds from `other` to this time, exact to well under a nanosecond for times
    /// near each other. Subtracting two `unixSeconds` is not.
    func secondsSince(_ other: TDMSTimestamp) -> Double {
        let whole = Int128(seconds) - Int128(other.seconds)
        let part = Int128(fraction) - Int128(other.fraction)
        return Double(whole) + Double(part) * 0x1p-64
    }

    /// The time this many seconds later (or earlier, when negative).
    func adding(seconds delta: Double) -> TDMSTimestamp {
        guard delta.isFinite else { return self }
        let whole = delta.rounded(.down)
        // Converting an out-of-range Double to an integer traps, so clamp first.
        let wholeSeconds = whole >= 0x1p63 ? Int64.max : whole < -0x1p63 ? Int64.min : Int64(whole)
        let scaled = (delta - whole) * 0x1p64
        let part = scaled >= 0x1p64 ? UInt64.max : UInt64(scaled)
        let (newFraction, carry) = fraction.addingReportingOverflow(part)
        return TDMSTimestamp(
            seconds: seconds.addingClamped(wholeSeconds).addingClamped(carry ? 1 : 0),
            fraction: newFraction
        )
    }

    // MARK: text

    /// `yyyy-MM-dd HH:mm:ss.SSS`, as shown in the table, the inspector and CSV export.
    /// Local times are followed by their UTC offset, which keeps times apart in the hour
    /// that repeats when daylight saving time ends.
    func text(in zone: TDMSTimeZone) -> String {
        text(in: zone == .local ? TimeZone.current : nil)
    }

    /// `text(in:)` for any time zone; nil is UTC, without an offset.
    func text(in zone: TimeZone?) -> String {
        let total = unixSeconds
        guard total.isFinite, abs(total) < Self.latest else { return "" }
        let whole = total.rounded(.down)
        let milliseconds = min(999, max(0, Int((total - whole) * 1000)))
        return Self.text(unixSeconds: Int64(whole), decimals: String(format: "%03d", milliseconds), zone: zone)
    }

    /// Like `text(in:)` but rounded to the microsecond, for the times of samples, which
    /// are often closer together than a millisecond.
    func microsecondText(in zone: TDMSTimeZone) -> String {
        microsecondText(in: zone == .local ? TimeZone.current : nil)
    }

    func microsecondText(in zone: TimeZone?) -> String {
        guard abs(unixSeconds) < Self.latest else { return "" }
        let product = fraction.multipliedFullWidth(by: 1_000_000)
        let microseconds = product.high + (product.low >= 1 << 63 ? 1 : 0)
        let whole = seconds - Int64(TDMSFormat.epochOffset) + Int64(microseconds / 1_000_000)
        return Self.text(unixSeconds: whole,
                         decimals: String(format: "%06d", Int(microseconds % 1_000_000)),
                         zone: zone)
    }

    /// Times further than this from 1970, in seconds, are garbage and shown as nothing.
    private static let latest = 1e15

    /// Computed directly so that formatting a million timestamps doesn't go through
    /// DateFormatter.
    private static func text(unixSeconds: Int64, decimals: String, zone: TimeZone?) -> String {
        let offset = zone?.secondsFromGMT(for: Date(timeIntervalSince1970: Double(unixSeconds))) ?? 0
        let shifted = unixSeconds + Int64(offset)
        var days = shifted / 86_400
        var secondsOfDay = shifted % 86_400
        if secondsOfDay < 0 {
            secondsOfDay += 86_400
            days -= 1
        }
        let (year, month, day) = civilFromDays(days)
        let text = String(format: "%04d-%02d-%02d %02d:%02d:%02d.",
                          year, month, day,
                          Int(secondsOfDay / 3600), Int(secondsOfDay % 3600 / 60), Int(secondsOfDay % 60))
        return text + decimals + (zone == nil ? "" : offsetText(offset))
    }

    /// "-05:00", or with seconds for local mean time, before zones were standardised.
    private static func offsetText(_ offset: Int) -> String {
        let size = abs(offset)
        let text = String(format: "%@%02d:%02d", offset < 0 ? "-" : "+", size / 3600, size % 3600 / 60)
        return size % 60 == 0 ? text : text + String(format: ":%02d", size % 60)
    }

    /// Days since 1970-01-01 to a civil date (Howard Hinnant's algorithm).
    private static func civilFromDays(_ days: Int64) -> (Int, Int, Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let year = yearOfEra + era * 400
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let mp = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return (Int(month <= 2 ? year + 1 : year), Int(month), Int(day))
    }
}

private extension Int64 {
    func addingClamped(_ other: Int64) -> Int64 {
        let (sum, overflow) = addingReportingOverflow(other)
        guard overflow else { return sum }
        return other < 0 ? .min : .max
    }
}

// MARK: - Placement

/// Where a channel goes on the graph's x-axis.
struct TDMSPlacement: Hashable, Sendable {
    /// Seconds from the axis's zero to the start of the channel.
    var offset: Double = 0
    /// Why the channel does not line up with the others, when it cannot.
    var note: String?

    /// Places channels by when they were recorded: `wf_start_time` plus
    /// `wf_start_offset`, with zero at the earliest of them. A channel that lacks what it
    /// takes is drawn from zero (or its own offset) with a note saying so, if others do
    /// have it. The result is in the order of `channels`.
    static func placements(for channels: [TDMSChannel]) -> [TDMSPlacement] {
        let sampled = channels.filter(\.isSampled)
        // Measured from one of the start times, to keep the precision of the differences.
        let reference = sampled.lazy.compactMap(\.startTime).first
        func start(_ channel: TDMSChannel) -> Double? {
            guard let time = channel.startTime, let reference else { return nil }
            return time.secondsSince(reference) + channel.startOffset
        }
        let earliest = sampled.compactMap(start).min() ?? 0

        return channels.map { channel in
            guard channel.isSampled else {
                // Drawn by sample number, which means nothing on an axis in seconds.
                return TDMSPlacement(note: sampled.isEmpty ? nil : "no sample rate")
            }
            if let start = start(channel) {
                return TDMSPlacement(offset: start - earliest)
            }
            return TDMSPlacement(offset: channel.startOffset,
                                 note: reference == nil ? nil : "no start time")
        }
    }
}

// MARK: - Table rows

/// What the table shows at the start of each row.
enum TDMSRowLabel: String, CaseIterable, Sendable {
    case index
    /// Seconds, as on the graph's axis.
    case elapsedTime
    /// The date and time each sample was taken.
    case dateTime

    static let settingKey = "tdms.table.rowLabel"

    var label: String {
        switch self {
        case .index:       return "Index"
        case .elapsedTime: return "Elapsed Time (s)"
        case .dateTime:    return "Date and Time"
        }
    }

    /// The kind of label to use when this one is chosen: dates need a start time and
    /// elapsed times a sample rate, in at least one of the channels.
    func available(for channels: [TDMSChannel]) -> TDMSRowLabel {
        let sampled = channels.filter(\.isSampled)
        if self == .index || sampled.isEmpty { return .index }
        if self == .dateTime, !sampled.contains(where: { $0.startTime != nil }) { return .elapsedTime }
        return self
    }
}

/// How a group's row labels are worked out from the sample number, counted from the
/// start of the channel.
enum TDMSRowTimes: Hashable, Sendable {
    case index
    /// Seconds from the same zero as the graph's axis, which is `offset` before the
    /// channel starts.
    case elapsed(interval: Double, offset: Double)
    case dateTime(interval: Double, start: TDMSTimestamp)

    var kind: TDMSRowLabel {
        switch self {
        case .index:    return .index
        case .elapsed:  return .elapsedTime
        case .dateTime: return .dateTime
        }
    }

    func text(forSample sample: Int, in zone: TDMSTimeZone) -> String {
        switch self {
        case .index:
            return String(sample)
        case let .elapsed(interval, offset):
            return String(format: "%.6f", offset + Double(sample) * interval)
        case let .dateTime(interval, start):
            return start.adding(seconds: Double(sample) * interval).microsecondText(in: zone)
        }
    }
}

/// Channels shown side by side in the table behind one column of row labels.
struct TDMSColumnGroup: Hashable, Sendable {
    let times: TDMSRowTimes
    /// The channels' sample rate, when the labels are times.
    let rate: Double?
    /// Why the group does not line up with the others, when it cannot.
    let note: String?
    var channels: [TDMSChannel]

    /// Splits the table's channels into groups whose samples were taken at the same
    /// times: a row is one sample number, so channels only share its time if they share a
    /// rate and a start. Groups come in the order of their first channels. Channels
    /// without a rate go by index, and a channel without a start time shows elapsed time
    /// even when dates are chosen. Labelled by index, everything is one group.
    static func groups(for channels: [TDMSChannel], labelledBy wanted: TDMSRowLabel) -> [TDMSColumnGroup] {
        let label = wanted.available(for: channels)
        guard label != .index else {
            return [TDMSColumnGroup(times: .index, rate: nil, note: nil, channels: channels)]
        }

        var groups: [TDMSColumnGroup] = []
        var groupPlacements: [TDMSPlacement] = []
        for (channel, placement) in zip(channels, TDMSPlacement.placements(for: channels)) {
            let rate = channel.isSampled ? channel.sampleRate : nil
            if let match = groups.indices.first(where: {
                groupPlacements[$0] == placement && isSameRate(groups[$0].rate, rate)
            }) {
                groups[match].channels.append(channel)
                continue
            }

            let times: TDMSRowTimes
            if let rate {
                if label == .dateTime, let start = channel.startTime {
                    times = .dateTime(interval: 1 / rate, start: start.adding(seconds: channel.startOffset))
                } else {
                    times = .elapsed(interval: 1 / rate, offset: placement.offset)
                }
            } else {
                times = .index
            }
            groups.append(TDMSColumnGroup(times: times, rate: rate, note: placement.note, channels: [channel]))
            groupPlacements.append(placement)
        }
        return groups
    }

    /// Rates worked out from an increment can differ in the last digit.
    private static func isSameRate(_ a: Double?, _ b: Double?) -> Bool {
        guard let a, let b else { return a == b }
        return abs(a - b) <= a * 1e-9
    }
}
