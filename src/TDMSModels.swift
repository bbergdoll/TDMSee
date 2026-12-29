import Foundation
import SwiftUI

struct TDMSFile: Identifiable, Hashable, Sendable {
    let id: UUID
    let url: URL
    let displayName: String
    let sizeBytes: Int64
    let properties: [TDMSProperty]
    let groups: [TDMSGroup]

    var channelCount: Int {
        groups.reduce(0) { $0 + $1.channels.count }
    }
}

struct TDMSGroup: Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let properties: [TDMSProperty]
    let channels: [TDMSChannel]
}

struct TDMSChannel: Identifiable, Hashable, @unchecked Sendable {
    let id: UUID
    let name: String
    let dataType: TDMSDataType
    let unit: String?
    let description: String?
    let properties: [TDMSProperty]
    let sampleRate: Double?
    /// `wf_start_time`, when the file has one that was filled in.
    var startTime: TDMSTimestamp? = nil
    /// `wf_start_offset`: seconds from the start time to the first sample.
    var startOffset: Double = 0
    let dataCount: Int
    /// True while `dataCount` is extrapolated from the part of the file indexed so far;
    /// it becomes exact once background indexing finishes.
    var dataCountIsEstimated: Bool = false
    let color: Color

    /// Whether the samples have times: without a rate they only have numbers.
    var isSampled: Bool { (sampleRate ?? 0) > 0 }
}

struct TDMSProperty: Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    /// The value as text, with every digit; timestamps are in UTC.
    let value: String
    /// The number itself, when the property is a double.
    var double: Double? = nil
    var isTimestamp = false

    /// The value as text, with a double rounded unless `fullPrecision` is set.
    func text(fullPrecision: Bool = false) -> String {
        (fullPrecision ? nil : double.map { Self.roundedText($0) }) ?? value
    }

    /// Nine significant digits, so a rate stored as 19.999999997777 reads 20.0. Digits
    /// before the decimal point are never rounded away.
    static func roundedText(_ number: Double) -> String {
        guard number.isFinite, number != number.rounded() else { return String(number) }
        let wholeDigits = abs(number) < 1 ? 0 : Int(log10(abs(number))) + 1
        let rounded = String(format: "%.*g", max(9, wholeDigits), number)
        return Double(rounded).map { String($0) } ?? String(number)
    }
}

enum TDMSDataType: String, Hashable {
    case float64
    case float32
    case int64
    case int32
    case int16
    case int8
    case uint64
    case uint32
    case uint16
    case uint8
    case string
    case timestamp
    case boolean
    case unknown
}

struct TDMSChannelData: Hashable, Sendable {
    let channelID: UUID
    /// One number per sample: zero for strings, Unix seconds for timestamps.
    let values: [Double]
    let stringValues: [String]?
    /// The exact times in a timestamp channel. Formatted only when shown.
    var timestamps: [TDMSTimestamp]? = nil
    /// Seconds from the start of the channel, when a sample rate is known.
    let times: [Double]?
    /// How the numbers are shown.
    var format = TDMSNumberFormat()

    /// The text of a sample in a string or timestamp channel, with timestamps in UTC.
    /// Nil for numbers.
    func text(at index: Int) -> String? {
        if let timestamps {
            return index < timestamps.count ? timestamps[index].text : nil
        }
        guard let stringValues, index < stringValues.count else { return nil }
        return stringValues[index]
    }

    /// The value at `x`, linearly interpolated between neighbouring samples, or nil
    /// outside the data. `x` is in seconds, or a sample index when there are no times.
    func value(at x: Double) -> Double? {
        let count = values.count
        guard count > 0 else { return nil }
        let times = times.flatMap { $0.count == count ? $0 : nil }
        func position(_ index: Int) -> Double { times?[index] ?? Double(index) }
        guard x >= position(0), x <= position(count - 1) else { return nil }

        // The first sample at or after x.
        var low = 0
        var high = count - 1
        while low < high {
            let mid = (low + high) / 2
            if position(mid) < x {
                low = mid + 1
            } else {
                high = mid
            }
        }
        guard low > 0 else { return values[0] }
        let x0 = position(low - 1)
        let x1 = position(low)
        // Landing on a sample gives that sample, whatever its neighbour holds.
        guard x < x1, x1 > x0 else { return values[low] }
        return values[low - 1] + (x - x0) / (x1 - x0) * (values[low] - values[low - 1])
    }
}

struct TDMSStatistics: Hashable, Sendable {
    let min: Double
    let max: Double
    let mean: Double
    let stdDev: Double
}

enum TDMSViewMode: String, CaseIterable, Sendable {
    case table
    case graph
}

enum TDMSChartZoomMode: String, CaseIterable, Sendable {
    case xAxisOnly
    case xAndY

    var menuTitle: String {
        switch self {
        case .xAxisOnly:
            return "X-Axis Only"
        case .xAndY:
            return "X and Y"
        }
    }
}

/// What pressing and dragging on the plot does.
enum TDMSChartTool: String, CaseIterable, Sendable {
    /// Drag a rectangle to zoom into it; click or scroll to zoom in steps.
    case zoom
    /// Drag to move the view; scroll to move along the x-axis.
    case pan
#if os(iOS)
    /// Drag to read out each channel's value. A finger cannot hover, so on iPad the
    /// cursor needs the drag to itself. On the Mac it follows the hovering pointer and
    /// is a separate setting that works alongside either tool.
    case cursor
#endif

    var label: String {
        switch self {
        case .zoom: return "Zoom"
        case .pan:  return "Pan"
#if os(iOS)
        case .cursor: return "Cursor"
#endif
        }
    }

    var systemImage: String {
        switch self {
        case .zoom: return "plus.magnifyingglass"
        case .pan:  return "arrow.up.and.down.and.arrow.left.and.right"
#if os(iOS)
        case .cursor: return "scope"
#endif
        }
    }
}

/// Which way a click zooms with the Zoom tool.
enum TDMSZoomDirection: String, CaseIterable, Sendable {
    case zoomIn
    case zoomOut

    var label: String {
        switch self {
        case .zoomIn:  return "Zoom In"
        case .zoomOut: return "Zoom Out"
        }
    }

    var systemImage: String {
        switch self {
        case .zoomIn:  return "plus.magnifyingglass"
        case .zoomOut: return "minus.magnifyingglass"
        }
    }
}

enum TDMSChartStyle: String, CaseIterable, Sendable {
    case line
    case points
    case lineAndPoints

    var label: String {
        switch self {
        case .line:          return "Line"
        case .points:        return "Points"
        case .lineAndPoints: return "Line + Points"
        }
    }

    var systemImage: String {
        switch self {
        case .line:          return "chart.xyaxis.line"
        case .points:        return "circle.grid.cross"
        case .lineAndPoints: return "point.topleft.down.to.point.bottomright.curvepath"
        }
    }
}

enum TDMSReaderError: LocalizedError, Hashable, Sendable {
    case unavailable
    case invalidFormat
    case unsupportedVersion
    case corruptedData
    case allocationFailure
    case ioFailure(String)
    case channelNotFound
    case unknown(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "No TDMS file is open. Open a file before reading channel data."
        case .invalidFormat:
            return "Invalid TDMS file format."
        case .unsupportedVersion:
            return "Unsupported TDMS file version."
        case .corruptedData:
            return "The TDMS file appears to be corrupted."
        case .allocationFailure:
            return "Memory allocation failed while reading the file."
        case .ioFailure(let message):
            return "I/O error: \(message)"
        case .channelNotFound:
            return "The requested channel could not be found."
        case .unknown(let message):
            return message
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .unavailable:
            return "Open a .tdms file, then select a channel."
        case .invalidFormat:
            return "Make sure the selected file has a .tdms extension and was exported correctly."
        case .unsupportedVersion:
            return "Re-export the file from a current version of LabVIEW or the TDMS API."
        case .corruptedData:
            return "Try re-exporting the file or obtaining a fresh copy."
        case .allocationFailure:
            return "Close other apps to free memory, then try again."
        case .ioFailure:
            return "Check file permissions and try again."
        case .channelNotFound:
            return "Select a different channel or reload the file."
        case .unknown:
            return nil
        }
    }
}

struct TDMSColorPalette {
    static let colors: [Color] = [
        .red, .blue, .green, .orange, .pink, .teal, .indigo, .brown, .mint, .cyan
    ]
}
