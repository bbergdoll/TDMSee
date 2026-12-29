import SwiftUI
import Charts
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

struct TDMSChartView: View {
    @ObservedObject var viewModel: TDMSViewModel
    @State private var cursorX: Double?

    var body: some View {
        let channels = viewModel.filteredSelectedChannels
        // Placed among all of them, so nothing shifts as the rest finish loading.
        let placements = Dictionary(
            uniqueKeysWithValues: zip(channels.map(\.id), TDMSPlacement.placements(for: channels))
        )
        let unitTitle: String = {
            let units = Set(channels.map { $0.unit ?? "Unitless" })
            if units.count == 1, let only = units.first { return only }
            return "Mixed Units"
        }()

        VStack(alignment: .leading, spacing: 24) {
            TDMSUnitChart(
                unit: unitTitle,
                channels: channels,
                labels: chartLabels(for: channels, placements: placements),
                placements: placements,
                dataMap: viewModel.channelData,
                cursorX: $cursorX
            )
            .frame(minHeight: 260)
        }
        .padding()
    }

    /// Legend labels for the plotted channels.
    ///
    /// A channel name is only unique within its group, so two groups can each offer a
    /// CANWaveformHigh. Those are qualified with the group name; everything else keeps
    /// its plain name so the common case stays readable. A channel that can't be lined up
    /// with the others says why.
    private func chartLabels(for channels: [TDMSChannel], placements: [UUID: TDMSPlacement]) -> [UUID: String] {
        var counts: [String: Int] = [:]
        for channel in channels {
            counts[channel.name, default: 0] += 1
        }

        var labels: [UUID: String] = [:]
        for channel in channels {
            if counts[channel.name, default: 0] > 1,
               let group = viewModel.groupName(forChannelID: channel.id) {
                labels[channel.id] = "\(group) · \(channel.name)"
            } else {
                labels[channel.id] = channel.name
            }
            if let note = placements[channel.id]?.note {
                labels[channel.id]? += " (\(note))"
            }
        }
        return labels
    }
}

struct TDMSUnitChart: View {
    let unit: String
    let channels: [TDMSChannel]
    /// Channel id -> legend label, group-qualified where names repeat.
    let labels: [UUID: String]
    /// Channel id -> where it starts on the x-axis.
    let placements: [UUID: TDMSPlacement]
    let dataMap: [UUID: TDMSChannelData]
    @Binding var cursorX: Double?
    @State private var visibleXLength: Double?
    @State private var visibleYDomain: ClosedRange<Double>?
    @State private var scrollX: Double = 0
    /// The data's extent when the viewport was last matched to it, to tell a view of
    /// everything from one that was zoomed.
    @State private var syncedX: ClosedRange<Double>?
    @State private var syncedY: ClosedRange<Double>?
#if os(macOS)
    @AppStorage(TDMSChartSettings.cursorEnabledKey) private var cursorModeEnabled = false
#endif
    @AppStorage(TDMSChartSettings.zoomModeKey)     private var zoomModeRawValue  = TDMSChartZoomMode.xAndY.rawValue
    @AppStorage(TDMSChartSettings.chartStyleKey)   private var chartStyleRawValue = TDMSChartStyle.line.rawValue
    @AppStorage(TDMSChartSettings.chartToolKey)     private var chartToolRawValue = TDMSChartTool.zoom.rawValue
    @AppStorage(TDMSNumberFormat.fullPrecisionKey)  private var fullPrecision = false
    @AppStorage(TDMSChartSettings.zoomDirectionKey) private var zoomDirectionRawValue = TDMSZoomDirection.zoomIn.rawValue
    /// The viewport when a pan drag or a pinch began. Each update is measured from
    /// there rather than accumulated, so the view tracks the pointer or fingers exactly.
    @State private var gestureStart: Viewport?
    @State private var pinchStart: Viewport?
    /// Where a pan drag was pressed, in the overlay's coordinate space.
    @State private var panStartLocation: CGPoint?
    /// Rubber-band selection, in the chart overlay's coordinate space. Non-nil only
    /// while a drag is in flight.
    @State private var selectionStart: CGPoint?
    @State private var selectionCurrent: CGPoint?
    /// The pointer over the plot, as a fraction of the plot area, plus the plot's size.
    /// Nil when the pointer is elsewhere, which is how scrolling outside the chart is
    /// left alone.
    @State private var hover: PlotHover?
    /// Zooms and pans go on the window's undo stack, so Edit › Undo (⌘Z) steps back
    /// through them and Redo forward again.
    @Environment(\.undoManager) private var undoManager
    /// Owns this chart's undo actions, so they can be dropped together when the
    /// plotted channels change or the graph goes away.
    @State private var undoTarget = ViewportUndoTarget()
    /// When the last scroll recorded an undo step; a run of scroll events close
    /// together is one step.
    @State private var lastScrollUndo = Date.distantPast
    /// Whether the newest undo step is one of this chart's, for the header button.
    @State private var canUndoViewChange = false
    @State private var canRedoViewChange = false
#if os(macOS)
    @State private var scrollEventMonitor: Any?
    @State private var scrollHandler = ScrollHandlerBox()
#endif

    /// Share of the data's y-range left clear above and below it in the default view.
    private static let yHeadroomFraction = 0.05
    /// Smallest visible share of the data's extent, the limit of zooming in. Along x it
    /// is a share of the shortest channel; see `leastXLength`.
    private static let minZoomFraction = 0.005
    /// Zoom factor of one click with the Zoom tool.
    private static let clickZoom = 2.0
    /// Zoom factor per scroll-wheel line.
    private static let lineZoom = 1.15
    /// Zoom per point of precise (trackpad) scrolling, as an exponent.
    private static let pixelZoom = 0.004
    /// Share of the visible width one scroll-wheel line pans.
    private static let linePan = 0.05
    /// A press that moves less than this (in points) is a click, not a drag.
    private static let clickSlop: CGFloat = 4
    /// Scroll events further apart than this start a new undo step.
    private static let scrollUndoGap: TimeInterval = 0.5
    private static let zoomActionName = "Zoom"
    private static let panActionName = "Pan"

    final class ViewportUndoTarget {}

#if os(macOS)
    /// Holds the scroll handler from the most recent render, for the event monitor.
    final class ScrollHandlerBox {
        var handle: ((NSEvent) -> NSEvent?)?
    }
#endif

    struct Viewport: Equatable {
        let scrollX: Double
        let visibleXLength: Double?
        let visibleYDomain: ClosedRange<Double>?
    }

    struct PlotHover: Equatable {
        let fraction: CGPoint
        let plotSize: CGSize
    }

    private var chartTool: TDMSChartTool {
        TDMSChartTool(rawValue: chartToolRawValue) ?? .zoom
    }

    /// Whether the value cursor is in use: a setting of its own on the Mac, where it
    /// follows the hovering pointer, and one of the tools on iPad.
    private var isCursorActive: Bool {
#if os(macOS)
        cursorModeEnabled
#else
        chartTool == .cursor
#endif
    }

    /// Explains the tools this platform offers.
    private static var toolHelp: String {
        let help = "Zoom: drag a rectangle, click or scroll to zoom. Pan: drag to move, scroll along x."
#if os(macOS)
        return help
#else
        return help + " Cursor: drag to read out values."
#endif
    }

    private var zoomMode: TDMSChartZoomMode {
        TDMSChartZoomMode(rawValue: zoomModeRawValue) ?? .xAndY
    }

    struct Series: Identifiable {
        let id: UUID
        let name: String
        let color: Color
        let x: [Double]
        let y: [Double]
    }

    struct ChartPoint: Identifiable {
        let id: String
        /// The channel this point came from. LineMark connects points that share a
        /// series value, so this has to be the channel's identity rather than its
        /// name — two groups can hold channels with the same name, and joining their
        /// points into one line produced a trace that was not in either channel.
        let seriesID: String
        let channelName: String
        let x: Double
        let y: Double
    }

    /// Builds chart-ready series filtered to the current viewport, then downsampled.
    ///
    /// Filtering to the visible x-range before downsampling ensures that when the user
    /// zooms in, the full resolution of data within the viewport is used (up to maxPoints)
    /// rather than the ~20 points that a global downsample would leave in the window.
    /// A 5 % margin on each side is added so that line segments connecting just-off-screen
    /// points render correctly at the viewport edges.
    private func buildSeries() -> [Series] {
        var result: [Series] = []
        result.reserveCapacity(channels.count)
        let maxPoints = 2000

        for channel in channels {
            guard let data = dataMap[channel.id] else { continue }
            let count = data.values.count
            guard count > 0 else { continue }

            let hasTimes = data.times != nil && data.times!.count == count
            let offset = offset(of: channel)

            // Determine full data x-extent for this channel.
            let dataMin: Double = offset + (hasTimes ? (data.times!.first ?? 0.0) : 0.0)
            let dataMax: Double = offset + (hasTimes ? (data.times!.last ?? Double(count - 1)) : Double(count - 1))
            let dataLen = dataMax - dataMin

            // Determine the filter window. When fully zoomed out (visibleXLength ≈ dataLen)
            // or unset, we include all points. When zoomed in, add a 5% margin on each side
            // so connecting line segments render properly at the viewport edges.
            let filterMin: Double
            let filterMax: Double
            if let xLen = visibleXLength, dataLen > 0, xLen < dataLen * 0.99 {
                let margin = xLen * 0.05
                filterMin = scrollX - margin
                filterMax = scrollX + xLen + margin
            } else {
                filterMin = dataMin
                filterMax = dataMax
            }

            // Collect points inside the filter window.
            var filteredX: [Double] = []
            var filteredY: [Double] = []
            filteredX.reserveCapacity(min(count, maxPoints * 2))
            filteredY.reserveCapacity(min(count, maxPoints * 2))

            for i in 0..<count {
                let x: Double = offset + (hasTimes ? data.times![i] : Double(i))
                if x >= filterMin && x <= filterMax {
                    filteredX.append(x)
                    filteredY.append(data.values[i])
                }
            }

            // Stride-downsample the filtered subset to maxPoints.
            let finalX: [Double]
            let finalY: [Double]
            if filteredX.count > maxPoints {
                let step = max(1, filteredX.count / maxPoints)
                var fx: [Double] = []
                var fy: [Double] = []
                fx.reserveCapacity(maxPoints + 1)
                fy.reserveCapacity(maxPoints + 1)
                var idx = 0
                while idx < filteredX.count {
                    fx.append(filteredX[idx])
                    fy.append(filteredY[idx])
                    idx += step
                }
                finalX = fx
                finalY = fy
            } else {
                finalX = filteredX
                finalY = filteredY
            }

            let label = labels[channel.id] ?? channel.name
            result.append(Series(id: channel.id, name: label, color: channel.color, x: finalX, y: finalY))
        }
        return result
    }

    private struct XDomain {
        let min: Double
        let max: Double
        let length: Double

        var range: ClosedRange<Double> {
            min...max
        }
    }

    private struct YDomain {
        let min: Double
        let max: Double
        let length: Double

        var range: ClosedRange<Double> {
            min...max
        }
    }

    /// Seconds from the axis's zero to the start of a channel.
    private func offset(of channel: TDMSChannel) -> Double {
        placements[channel.id]?.offset ?? 0
    }

    /// Where a channel's loaded samples begin and end on the x-axis.
    private func xExtent(of channel: TDMSChannel) -> ClosedRange<Double>? {
        guard let data = dataMap[channel.id], !data.values.isEmpty else { return nil }
        let count = data.values.count
        let offset = offset(of: channel)
        if let times = data.times, times.count == count, times[count - 1] >= times[0] {
            return (offset + times[0])...(offset + times[count - 1])
        }
        return offset...(offset + Double(count - 1))
    }

    /// The least that zooming along x can show. Channels recorded far apart make the full
    /// extent mostly gap, so this goes by the shortest channel instead.
    private func leastXLength(in domain: XDomain) -> Double {
        let shortest = channels
            .compactMap { xExtent(of: $0) }
            .map { $0.upperBound - $0.lowerBound }
            .filter { $0 > 0 }
            .min() ?? domain.length
        return Swift.min(shortest, domain.length) * Self.minZoomFraction
    }

    /// Computes the full x-domain directly from raw channel data (not from the downsampled series).
    /// This ensures the domain does not shrink when zoomed in.
    private func fullXDomain() -> XDomain? {
        var minValue = Double.greatestFiniteMagnitude
        var maxValue = -Double.greatestFiniteMagnitude
        for channel in channels {
            guard let extent = xExtent(of: channel) else { continue }
            minValue = min(minValue, extent.lowerBound)
            maxValue = max(maxValue, extent.upperBound)
        }
        guard minValue.isFinite, maxValue.isFinite, maxValue > minValue else { return nil }
        return XDomain(min: minValue, max: maxValue, length: maxValue - minValue)
    }

    /// Computes the full y-domain directly from raw channel data (not from the downsampled series).
    private func fullYDomain() -> YDomain? {
        var minValue = Double.greatestFiniteMagnitude
        var maxValue = -Double.greatestFiniteMagnitude
        var hasValues = false
        for channel in channels {
            guard let data = dataMap[channel.id], !data.values.isEmpty else { continue }
            guard let localMin = data.values.min(), let localMax = data.values.max() else { continue }
            hasValues = true
            minValue = min(minValue, localMin)
            maxValue = max(maxValue, localMax)
        }
        guard hasValues, minValue.isFinite, maxValue.isFinite, maxValue >= minValue else { return nil }
        if maxValue == minValue {
            // Pad constant series to keep Swift Charts from creating a zero-height range.
            let delta = max(1e-9, abs(maxValue) * 0.01)
            return YDomain(min: minValue - delta, max: maxValue + delta, length: 2 * delta)
        }
        // Headroom above and below, so the extremes of a trace are visible as peaks
        // rather than being flattened against the top and bottom of the plot.
        let padding = (maxValue - minValue) * Self.yHeadroomFraction
        let lower = minValue - padding
        let upper = maxValue + padding
        return YDomain(min: lower, max: upper, length: upper - lower)
    }

    /// Moves the cursor to `location` (overlay coordinates), held inside the plot so a
    /// finger sliding past its edge reads the last value rather than nothing.
    private func moveCursor(to location: CGPoint, in frame: CGRect) {
        moveCursor(toFraction: plotFraction(of: location, in: frame).x)
    }

    /// Moves the cursor to a fraction of the way across the visible x range.
    private func moveCursor(toFraction fraction: CGFloat) {
        let range = visibleXRange
        cursorX = range.lowerBound + Double(fraction) * (range.upperBound - range.lowerBound)
    }

    /// Drops a cursor left behind by a read window that has moved on. While the new
    /// window loads there is no domain to judge by, so the cursor is kept until there is.
    private func clearCursorOutsideData() {
        if let cursorX, let domain, !domain.range.contains(cursorX) {
            self.cursorX = nil
        }
    }

    /// The x window actually rendered, derived from the same scrollX and
    /// visibleXLength that every zoom and pan path already writes to.
    private var visibleXRange: ClosedRange<Double> {
        guard let domain else { return 0.0...1.0 }
        let length = min(visibleXLength ?? domain.length, domain.length)
        return normalizedRange(lower: scrollX, upper: scrollX + length, fallback: domain.range)
    }

    /// Zooms to the region the user dragged out.
    ///
    /// In x-only mode the vertical extent of the drag is ignored, so a careless
    /// diagonal still gives the x range the user meant.
    private func zoomToSelection(from start: CGPoint, to end: CGPoint, proxy: ChartProxy, geometry: GeometryProxy) {
        guard let xDomain = domain, let plotFrame = proxy.plotFrame else { return }
        let frame = geometry[plotFrame]
        let zoomMode = TDMSChartZoomMode(rawValue: zoomModeRawValue) ?? .xAndY

        let left = Swift.min(start.x, end.x) - frame.origin.x
        let right = Swift.max(start.x, end.x) - frame.origin.x
        guard let a: Double = proxy.value(atX: left),
              let b: Double = proxy.value(atX: right) else { return }

        let lower = Swift.min(a, b)
        let upper = Swift.max(a, b)
        // Refuse to zoom past the resolution the reader can supply.
        let minLength = leastXLength(in: xDomain)
        visibleXLength = Swift.min(Swift.max(upper - lower, minLength), xDomain.length)
        scrollX = lower
        clampScrollX(to: xDomain)

        guard zoomMode == .xAndY, let yDomain else { return }
        let top = Swift.min(start.y, end.y) - frame.origin.y
        let bottom = Swift.max(start.y, end.y) - frame.origin.y
        // y is inverted in view space: the top of the rectangle is the larger value.
        guard let high: Double = proxy.value(atY: top),
              let low: Double = proxy.value(atY: bottom) else { return }
        visibleYDomain = normalizedRange(
            lower: Swift.min(low, high),
            upper: Swift.max(low, high),
            fallback: yDomain.range
        )
        clampYDomain(to: yDomain)
    }

    /// The band drawn while dragging. In x-only mode it spans the full plot height,
    /// which is also what the zoom will do.
    @ViewBuilder
    private func selectionRectangle(in geometry: GeometryProxy, proxy: ChartProxy) -> some View {
        if let start = selectionStart, let current = selectionCurrent, let plotFrame = proxy.plotFrame {
            let frame = geometry[plotFrame]
            let zoomMode = TDMSChartZoomMode(rawValue: zoomModeRawValue) ?? .xAndY
            let x = Swift.min(start.x, current.x)
            let width = Swift.abs(current.x - start.x)
            let y = zoomMode == .xAndY ? Swift.min(start.y, current.y) : frame.minY
            let height = zoomMode == .xAndY ? Swift.abs(current.y - start.y) : frame.height

            Rectangle()
                .fill(Color.accentColor.opacity(0.15))
                .overlay(Rectangle().stroke(Color.accentColor.opacity(0.6), lineWidth: 1))
                .frame(width: width, height: height)
                .position(x: x + width / 2, y: y + height / 2)
                .allowsHitTesting(false)
        }
    }

    /// Zooms by `factor` (above 1 zooms in, below 1 out), keeping the value at plot
    /// fraction `at` (from the plot's left and top edges) where it is on screen: the
    /// point under a click, the scroll wheel or a pinch stays put. In x-only mode the
    /// y range is left alone.
    private func zoom(by factor: Double, at fraction: CGPoint) {
        guard factor.isFinite, factor > 0, let xDomain = domain else { return }
        let fx = min(max(Double(fraction.x), 0), 1)
        let fy = min(max(Double(fraction.y), 0), 1)

        let vx = visibleXRange
        let currentX = vx.upperBound - vx.lowerBound
        let anchorX = vx.lowerBound + fx * currentX
        let length = min(max(currentX / factor, leastXLength(in: xDomain)), xDomain.length)
        visibleXLength = length
        scrollX = anchorX - fx * length
        clampScrollX(to: xDomain)

        guard zoomMode == .xAndY, let yDomain else { return }
        let vy = visibleYDomain ?? yDomain.range
        let currentY = vy.upperBound - vy.lowerBound
        // Screen y grows downwards, so the top of the plot is the larger value.
        let anchorY = vy.upperBound - fy * currentY
        let span = min(max(currentY / factor, yDomain.length * Self.minZoomFraction), yDomain.length)
        let upper = anchorY + fy * span
        visibleYDomain = normalizedRange(lower: upper - span, upper: upper, fallback: yDomain.range)
        clampYDomain(to: yDomain)
    }

    /// Zooms in or out around the centre of the plot, for the menu commands.
    private func zoomIn() {
        recordingUndo { zoom(by: Self.clickZoom, at: CGPoint(x: 0.5, y: 0.5)) }
    }

    private func zoomOut() {
        recordingUndo { zoom(by: 1 / Self.clickZoom, at: CGPoint(x: 0.5, y: 0.5)) }
    }

    private var currentViewport: Viewport {
        Viewport(scrollX: scrollX, visibleXLength: visibleXLength, visibleYDomain: visibleYDomain)
    }

    private func restore(_ viewport: Viewport) {
        scrollX = viewport.scrollX
        visibleXLength = viewport.visibleXLength
        visibleYDomain = viewport.visibleYDomain
    }

    /// Where `location` (overlay coordinates) falls in the plot area, as fractions
    /// from its left and top edges, clamped to the plot.
    private func plotFraction(of location: CGPoint, in frame: CGRect) -> CGPoint {
        guard frame.width > 0, frame.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let fx = (location.x - frame.minX) / frame.width
        let fy = (location.y - frame.minY) / frame.height
        return CGPoint(x: min(max(fx, 0), 1), y: min(max(fy, 0), 1))
    }

    /// Moves the view so the data under the pointer when the pan began follows it,
    /// without leaving the data's extent. `translation` is in points.
    private func pan(by translation: CGSize, from start: Viewport, plotSize: CGSize) {
        guard let xDomain = domain, plotSize.width > 0, plotSize.height > 0 else { return }
        restore(start)
        let xLength = min(visibleXLength ?? xDomain.length, xDomain.length)
        scrollX -= Double(translation.width / plotSize.width) * xLength
        clampScrollX(to: xDomain)

        guard let yDomain else { return }
        let vy = visibleYDomain ?? yDomain.range
        // Dragging down shows higher values: screen y grows downwards.
        let delta = Double(translation.height / plotSize.height) * (vy.upperBound - vy.lowerBound)
        shiftYDomain(by: delta, within: yDomain)
    }

    /// Moves the view along x by `fraction` of the visible width (positive moves
    /// later in the data).
    private func scrollXBy(fraction: Double) {
        guard let xDomain = domain else { return }
        let length = min(visibleXLength ?? xDomain.length, xDomain.length)
        scrollX += fraction * length
        clampScrollX(to: xDomain)
    }

    /// Ends any drag in flight, for example when the tool changes under it.
    private func cancelDrags() {
        selectionStart = nil
        selectionCurrent = nil
        panStartLocation = nil
        gestureStart = nil
        pinchStart = nil
    }

    /// Records `before` as an undo step named `name`, unless nothing changed. Undoing
    /// it registers the reverse, which is what Redo performs.
    private func registerUndo(restoring before: Viewport, name: String) {
        guard let undoManager, before != currentViewport else { return }
        undoManager.registerUndo(withTarget: undoTarget) { _ in
            let after = currentViewport
            restore(before)
            clampToData()
            registerUndo(restoring: after, name: name)
        }
        undoManager.setActionName(name)
        refreshUndoState()
    }

    /// Runs `change` on the viewport and records it as one undo step.
    private func recordingUndo(_ name: String = zoomActionName, _ change: () -> Void) {
        let before = currentViewport
        change()
        registerUndo(restoring: before, name: name)
    }

    /// Like `recordingUndo`, but a burst of scroll events makes a single step.
    private func recordingScrollUndo(_ name: String, _ change: () -> Void) {
        let now = Date()
        let startsStep = now.timeIntervalSince(lastScrollUndo) > Self.scrollUndoGap
            || undoManager?.undoActionName != name
        lastScrollUndo = now
        if startsStep {
            recordingUndo(name, change)
        } else {
            change()
        }
    }

    /// Forgets this chart's undo steps: they describe a view that no longer exists.
    private func clearUndo() {
        undoManager?.removeAllActions(withTarget: undoTarget)
        lastScrollUndo = .distantPast
        refreshUndoState()
    }

    private func refreshUndoState() {
        let names = [Self.zoomActionName, Self.panActionName]
        canUndoViewChange = undoManager.map { $0.canUndo && names.contains($0.undoActionName) } ?? false
        canRedoViewChange = undoManager.map { $0.canRedo && names.contains($0.redoActionName) } ?? false
    }

    /// Keeps a restored viewport inside the data, which may have been re-read since.
    private func clampToData() {
        if let domain {
            if let length = visibleXLength { visibleXLength = Swift.min(length, domain.length) }
            clampScrollX(to: domain)
        }
        if let yDomain, visibleYDomain != nil {
            clampYDomain(to: yDomain)
        }
    }

    /// Resets x/y viewport to full extents for current series.
    private func resetZoom(domain: XDomain) {
        visibleXLength = domain.length
        scrollX = domain.min
        if let yDomain {
            visibleYDomain = yDomain.range
        }
    }

    private var seriesList: [Series] {
        buildSeries()
    }

    /// Full x-domain from raw data — does NOT shrink when zoomed in.
    private var domain: XDomain? {
        fullXDomain()
    }

    /// Full y-domain from raw data — reflects the entire dataset range.
    private var yDomain: YDomain? {
        fullYDomain()
    }

    private var chartPoints: [ChartPoint] {
        var points: [ChartPoint] = []
        points.reserveCapacity(seriesList.reduce(0) { $0 + $1.y.count })
        for series in seriesList {
            for idx in series.y.indices {
                points.append(
                    ChartPoint(
                        id: "\(series.id.uuidString)-\(idx)",
                        seriesID: series.id.uuidString,
                        channelName: series.name,
                        x: series.x[idx],
                        y: series.y[idx]
                    )
                )
            }
        }
        return points
    }

    /// Identity string for the set of selected channels. Derived directly from `channels`
    /// so it does not trigger an extra call to `buildSeries()` on every render.
    private var seriesIdentity: String {
        channels
            .map { $0.id.uuidString }
            .sorted()
            .joined(separator: "|")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerView

            chartView

            cursorReadoutView
        }
        .onChange(of: isCursorActive) {
            if !isCursorActive {
                cursorX = nil
            }
        }
    }

    /// The header row: unit title, chart tools and view actions. On a wide window it is
    /// one row. A narrow one (an 11-inch iPad in portrait has about 500pt beside the
    /// channel list) cannot fit every control on a line, and squeezing them stretched
    /// buttons and pushed the row past both edges of the window, so the controls wrap
    /// onto a second row, then a third, as space runs out. The title and the actions
    /// stay on the first row, where they are in the one-row layout too.
    private var headerView: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                headerTitle
                Spacer(minLength: 8)
                toolControls
                viewControls
                actionControls
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    headerTitle
                    Spacer(minLength: 8)
                    actionControls
                }
                HStack {
                    toolControls
                    viewControls
                    Spacer(minLength: 0)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    headerTitle
                    Spacer(minLength: 8)
                    actionControls
                }
                HStack {
                    toolControls
                    Spacer(minLength: 0)
                }
                HStack {
                    viewControls
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var headerTitle: some View {
        // In the narrowest layout the title shares its row only with the actions, and
        // a very long unit name truncates rather than wrapping or pushing them off.
        Text(unit)
            .font(.headline)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    /// Tool and click direction. Only meaningful once there is data to zoom.
    @ViewBuilder
    private var toolControls: some View {
        if domain != nil {
            HStack {
                Picker("Tool", selection: $chartToolRawValue) {
                    ForEach(TDMSChartTool.allCases, id: \.rawValue) { tool in
                        Label(tool.label, systemImage: tool.systemImage)
                            .tag(tool.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help(Self.toolHelp)

                // Which way a click zooms. It only applies to the Zoom tool, so with the
                // others it stays in place but disabled, rather than moving the controls around it.
                Picker("Click Zooms", selection: $zoomDirectionRawValue) {
                    ForEach(TDMSZoomDirection.allCases, id: \.rawValue) { direction in
                        Image(systemName: direction.systemImage)
                            .accessibilityLabel(direction.label)
                            .tag(direction.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(chartTool != .zoom)
                .help("Whether a click zooms in or out. Hold Option to do the opposite.")
            }
        }
    }

    /// Zoom axes and chart style menus.
    private var viewControls: some View {
        HStack {
            Picker("Zoom Axes", selection: $zoomModeRawValue) {
                ForEach(TDMSChartZoomMode.allCases, id: \.rawValue) { mode in
                    Text("Zoom Axes: \(mode.menuTitle)").tag(mode.rawValue)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .help("Whether zooming changes only the x-axis or both axes")

            // Chart style picker
            Picker("Style", selection: $chartStyleRawValue) {
                ForEach(TDMSChartStyle.allCases, id: \.rawValue) { style in
                    Label(style.label, systemImage: style.systemImage)
                        .tag(style.rawValue)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .help("Chart style")
            .frame(width: 130)
        }
    }

    /// Undo and reset, preceded on the Mac by the cursor toggle.
    @ViewBuilder
    private var actionControls: some View {
        if let domain {
            HStack(spacing: 8) {
#if os(macOS)
                // An icon toggle that shows its state by being highlighted. A "Cursor On"
                // / "Cursor Off" text label read as either a state or an action, and was
                // the one control narrow layouts squeezed, wrapping it onto two lines.
                Toggle(isOn: $cursorModeEnabled) {
                    Label("Cursor", systemImage: "scope")
                }
                .toggleStyle(.button)
                .labelStyle(.iconOnly)
                .help("Show a cursor that reads out values under the pointer")
                .accessibilityValue(cursorModeEnabled ? "On" : "Off")
#endif

                Group {
                    Button {
                        undoManager?.undo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .disabled(!canUndoViewChange)
                    .help("Undo the last zoom or pan (⌘Z)")
                    .accessibilityLabel("Undo Zoom")
                    Button("Reset") {
                        recordingUndo { resetZoom(domain: domain) }
                    }
                }
                .buttonStyle(.borderless)
            }
            .fixedSize()
        }
    }

    private var chartView: some View {
        let styleDomain = seriesList.map { $0.name }
        let styleRange = seriesList.map { $0.color }
        let fullYRange = yDomain?.range ?? 0.0...1.0
        let safeYRange = normalizedRange(
            lower: (visibleYDomain ?? fullYRange).lowerBound,
            upper: (visibleYDomain ?? fullYRange).upperBound,
            fallback: fullYRange
        )

        let chartStyle = TDMSChartStyle(rawValue: chartStyleRawValue) ?? .line
#if os(macOS)
        scrollHandler.handle = { handleScroll($0) }
#endif

        let baseChart = Chart {
            ForEach(chartPoints) { point in
                // Line mark — shown for .line and .lineAndPoints
                if chartStyle == .line || chartStyle == .lineAndPoints {
                    LineMark(
                        x: .value("Time (s)", point.x),
                        y: .value("Y", point.y),
                        series: .value("Series", point.seriesID)
                    )
                    .foregroundStyle(by: .value("Channel", point.channelName))
                    .lineStyle(.init(lineWidth: 2))
                    .interpolationMethod(.linear)
                }

                // Point mark — shown for .points and .lineAndPoints
                if chartStyle == .points || chartStyle == .lineAndPoints {
                    PointMark(
                        x: .value("Time (s)", point.x),
                        y: .value("Y", point.y)
                    )
                    .foregroundStyle(by: .value("Channel", point.channelName))
                    .symbolSize(chartStyle == .lineAndPoints ? 20 : 36)
                }
            }

            if let cursorX = cursorX {
                RuleMark(x: .value("Time (s)", cursorX))
                    .foregroundStyle(.secondary)
                    .lineStyle(.init(lineWidth: 1, dash: [4]))
            }
        }
        .chartLegend(position: .top, alignment: .leading)
        .chartForegroundStyleScale(domain: styleDomain, range: styleRange)
        // The x viewport is an explicit scale rather than chartScrollableAxes +
        // chartScrollPosition. Those wrap the Chart in a scroll view which, on macOS,
        // owns dragging and magnification outright — any gesture attached outside it
        // loses, which is why pinch and drag both did nothing. scrollX and
        // visibleXLength remain the source of truth; only the rendering changed.
        .chartXScale(domain: visibleXRange)
        .chartYScale(domain: safeYRange)
        // Swift Charts happily draws marks that fall outside the scale domain, and
        // buildSeries deliberately keeps a 5% margin of off-screen points so line
        // segments join up at the edges. The scroll view used to clip them; without it
        // they spill across the whole view, so clip the plot area explicitly.
        .chartPlotStyle { plotArea in
            plotArea.clipped()
        }

        return baseChart
        .onAppear {
            syncVisibleDomain()
#if os(macOS)
            installScrollMonitorIfNeeded()
#endif
        }
        .onDisappear {
            hover = nil
            clearUndo()
#if os(macOS)
            removeScrollMonitor()
#endif
        }
        .onChange(of: seriesList.count) {
            syncVisibleDomain()
        }
        .onChange(of: domain?.range) {
            syncVisibleDomain()
            clearCursorOutsideData()
        }
        .onChange(of: seriesIdentity) {
            // Reset viewport when the set of plotted channels changes.
            resetDomainsForCurrentSeries()
        }
        // One overlay owns every pointer interaction. Sitting inside the chart rather
        // than around it, it is the first responder for the gestures below.
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
#if os(iOS)
                    // A finger cannot hover, so with the Cursor tool, touching or dragging
                    // moves the cursor. Attached first, this wins over the drag below
                    // and still lets a pinch zoom.
                    .gesture(TDMSCursorTouchGesture(isEnabled: isCursorActive) { location in
                        guard let plotFrame = proxy.plotFrame else { return }
                        moveCursor(to: location, in: geometry[plotFrame])
                    })
#endif
                    .gesture(
                        // minimumDistance 0 so a plain click still arrives; onEnded
                        // decides whether it was a click or a drag.
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard let plotFrame = proxy.plotFrame else { return }
                                switch chartTool {
                                case .zoom:
                                    if selectionStart == nil {
                                        selectionStart = value.startLocation
                                    }
                                    selectionCurrent = value.location
                                case .pan:
                                    if panStartLocation == nil {
                                        panStartLocation = value.startLocation
                                        gestureStart = currentViewport
                                    }
                                    guard let start = gestureStart else { return }
                                    pan(by: value.translation, from: start, plotSize: geometry[plotFrame].size)
#if os(iOS)
                                case .cursor:
                                    // Fingers are handled above. This is a trackpad or
                                    // mouse, which stops hovering while pressed.
                                    moveCursor(to: value.location, in: geometry[plotFrame])
#endif
                                }
                            }
                            .onEnded { value in
                                if panStartLocation != nil {
                                    if let start = gestureStart {
                                        registerUndo(restoring: start, name: Self.panActionName)
                                    }
                                    panStartLocation = nil
                                    gestureStart = nil
                                    return
                                }
                                guard let start = selectionStart else { return }
                                selectionStart = nil
                                selectionCurrent = nil

                                let isClick = abs(value.location.x - start.x) < Self.clickSlop
                                    && abs(value.location.y - start.y) < Self.clickSlop
                                guard isClick else {
                                    recordingUndo {
                                        zoomToSelection(from: start, to: value.location, proxy: proxy, geometry: geometry)
                                    }
                                    return
                                }
                                // A click zooms around the clicked point; Option inverts
                                // the direction.
                                guard let plotFrame = proxy.plotFrame else { return }
                                var zoomsIn = TDMSZoomDirection(rawValue: zoomDirectionRawValue) != .zoomOut
#if os(macOS)
                                // The event being handled carries the modifiers held for
                                // this click; NSEvent.modifierFlags only sees the keyboard now.
                                let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                                if flags.contains(.option) { zoomsIn.toggle() }
#endif
                                recordingUndo {
                                    zoom(by: zoomsIn ? Self.clickZoom : 1 / Self.clickZoom,
                                         at: plotFraction(of: start, in: geometry[plotFrame]))
                                }
                            }
                    )
                    .simultaneousGesture(
                        MagnifyGesture()
                            .onChanged { value in
                                guard let plotFrame = proxy.plotFrame else { return }
                                if pinchStart == nil {
                                    pinchStart = currentViewport
                                }
                                guard let start = pinchStart else { return }
                                // Measured from where the pinch began, around the point
                                // between the fingers.
                                restore(start)
                                let anchor = CGPoint(
                                    x: value.startAnchor.x * geometry.size.width,
                                    y: value.startAnchor.y * geometry.size.height
                                )
                                zoom(by: Double(value.magnification),
                                     at: plotFraction(of: anchor, in: geometry[plotFrame]))
                            }
                            .onEnded { _ in
                                if let start = pinchStart {
                                    registerUndo(restoring: start, name: Self.zoomActionName)
                                }
                                pinchStart = nil
                            }
                    )
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let plotFrame = proxy.plotFrame else { return }
                            let frame = geometry[plotFrame]
                            hover = PlotHover(fraction: plotFraction(of: location, in: frame), plotSize: frame.size)
                            // The cursor readout follows the pointer across the plot.
                            if isCursorActive, frame.contains(location),
                               let xValue: Double = proxy.value(atX: location.x - frame.minX) {
                                cursorX = xValue
                            }
                        case .ended:
                            hover = nil
                        }
                    }
#if os(macOS)
                    .pointerStyle(chartTool == .zoom ? .rectSelection
                                  : panStartLocation != nil ? .grabActive : .grabIdle)
#endif
                    .overlay {
                        selectionRectangle(in: geometry, proxy: proxy)
                    }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .tdmsChartZoomIn)) { _ in
            zoomIn()
        }
        .onReceive(NotificationCenter.default.publisher(for: .tdmsChartZoomOut)) { _ in
            zoomOut()
        }
        // Only when the newest step is a zoom or pan: the same undo stack can hold edits
        // to the read-window fields, which this command must not reach.
        .onReceive(NotificationCenter.default.publisher(for: .tdmsChartUndoZoom)) { _ in
            if canUndoViewChange { undoManager?.undo() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .tdmsChartRedoZoom)) { _ in
            if canRedoViewChange { undoManager?.redo() }
        }
        .onChange(of: chartToolRawValue) {
            cancelDrags()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidCloseUndoGroup)) { _ in
            refreshUndoState()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidUndoChange)) { _ in
            refreshUndoState()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidRedoChange)) { _ in
            refreshUndoState()
        }
        .onReceive(NotificationCenter.default.publisher(for: .tdmsChartResetZoom)) { _ in
            guard let domain else { return }
            recordingUndo { resetZoom(domain: domain) }
        }
    }

#if os(macOS)
    /// Installs a local scroll-wheel monitor for the plot on macOS.
    ///
    /// With the Zoom tool scrolling zooms around the pointer; with the Pan tool it
    /// moves along the x-axis. Holding ⌘ zooms with either tool. Scrolling anywhere
    /// but over the plot is passed on untouched.
    private func installScrollMonitorIfNeeded() {
        guard scrollEventMonitor == nil else { return }
        // The monitor outlives this copy of the view, so it calls whichever handler the
        // latest render left in the box rather than capturing this one's settings.
        scrollEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [scrollHandler] event in
            scrollHandler.handle?(event) ?? event
        }
    }

    private func handleScroll(_ event: NSEvent) -> NSEvent? {
            guard let hover, domain != nil else { return event }
            // Wheels report lines; trackpads report precise point deltas.
            let precise = event.hasPreciseScrollingDeltas
            let dx = Double(event.scrollingDeltaX)
            let dy = Double(event.scrollingDeltaY)

            if chartTool == .zoom || event.modifierFlags.contains(.command) {
                guard dy != 0 else { return nil }
                let factor = precise ? exp(dy * Self.pixelZoom) : pow(Self.lineZoom, dy)
                recordingScrollUndo(Self.zoomActionName) {
                    zoom(by: factor, at: hover.fraction)
                }
            } else {
                // Pan tool: whichever way the wheel or fingers move, the view moves
                // along x.
                let d = abs(dx) > abs(dy) ? dx : dy
                guard d != 0 else { return nil }
                let fraction = precise
                    ? -d / Swift.max(Double(hover.plotSize.width), 1)
                    : -d * Self.linePan
                recordingScrollUndo(Self.panActionName) {
                    scrollXBy(fraction: fraction)
                }
            }
            // The data moved under a still pointer, so the cursor has to catch up.
            if isCursorActive {
                moveCursor(toFraction: hover.fraction.x)
            }
            return nil
    }

    /// Removes the macOS scroll monitor when chart disappears.
    private func removeScrollMonitor() {
        guard let monitor = scrollEventMonitor else { return }
        NSEvent.removeMonitor(monitor)
        scrollEventMonitor = nil
    }
#endif

    @ViewBuilder
    private var cursorReadoutView: some View {
        if let cursorX {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(format: "Time: %.6f s", cursorX))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                // Read from the loaded samples, not the thinned-out points the chart
                // draws, so narrow peaks are not missed and zooming changes nothing.
                ForEach(channels) { channel in
                    if let y = dataMap[channel.id]?.value(at: cursorX - offset(of: channel)) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(channel.color)
                                .frame(width: 8, height: 8)
                            Text(labels[channel.id] ?? channel.name)
                                .font(.caption)
                            Spacer()
                            Text(dataMap[channel.id]?.format.derivedText(for: y, fullPrecision: fullPrecision) ?? "")
                                .font(.caption.monospacedDigit())
                        }
                    }
                }
            }
            .padding(8)
            .glassEffect(in: RoundedRectangle(cornerRadius: 8))
        }
    }

    /// Initializes and clamps visible chart domains after data/series changes. A view of
    /// everything keeps showing everything as more channels finish loading.
    private func syncVisibleDomain() {
        let (lastX, lastY) = (syncedX, syncedY)
        rememberExtent()
        if let lastX, showsAll(of: lastX) { visibleXLength = nil }
        if lastY != nil, visibleYDomain == lastY { visibleYDomain = nil }
        guard let domain else {
            visibleXLength = nil
            visibleYDomain = nil
            scrollX = 0
            return
        }
        if visibleXLength == nil {
            visibleXLength = domain.length
            scrollX = domain.min
        } else if let current = visibleXLength {
            visibleXLength = min(current, domain.length)
        }
        if let yDomain {
            if visibleYDomain == nil {
                visibleYDomain = yDomain.range
            } else {
                clampYDomain(to: yDomain)
            }
        } else {
            visibleYDomain = nil
        }
        clampScrollX(to: domain)
    }

    private func rememberExtent() {
        syncedX = domain?.range
        syncedY = yDomain?.range
    }

    /// Whether the viewport spans the whole of `extent`, give or take rounding.
    private func showsAll(of extent: ClosedRange<Double>) -> Bool {
        guard let visibleXLength else { return true }
        let length = extent.upperBound - extent.lowerBound
        let tolerance = length * 1e-9
        return visibleXLength >= length - tolerance && abs(scrollX - extent.lowerBound) <= tolerance
    }

    /// Keeps the visible x-window fully inside available data bounds.
    private func clampScrollX(to domain: XDomain) {
        let length = visibleXLength ?? domain.length
        let maxScrollStart = max(domain.min, domain.max - length)
        if scrollX < domain.min {
            scrollX = domain.min
        } else if scrollX > maxScrollStart {
            scrollX = maxScrollStart
        }
    }

    /// Keeps the visible y-window bounded by the full y-domain.
    private func clampYDomain(to yDomain: YDomain) {
        guard let current = visibleYDomain else {
            visibleYDomain = yDomain.range
            return
        }
        let minSpan = yDomain.length * 0.005
        let span = min(max(current.upperBound - current.lowerBound, minSpan), yDomain.length)
        let center = (current.lowerBound + current.upperBound) * 0.5
        var lower = center - span * 0.5
        var upper = center + span * 0.5
        if lower < yDomain.min {
            upper += (yDomain.min - lower)
            lower = yDomain.min
        }
        if upper > yDomain.max {
            lower -= (upper - yDomain.max)
            upper = yDomain.max
        }
        if lower < yDomain.min { lower = yDomain.min }
        if upper > yDomain.max { upper = yDomain.max }
        visibleYDomain = normalizedRange(lower: lower, upper: upper, fallback: yDomain.range)
    }

    /// Resets chart viewport when selected series identity changes.
    private func resetDomainsForCurrentSeries() {
        clearUndo()
        rememberExtent()
        guard let xDomain = domain else {
            visibleXLength = nil
            visibleYDomain = nil
            scrollX = 0
            cursorX = nil
            return
        }
        visibleXLength = xDomain.length
        scrollX = xDomain.min
        if let yDomain {
            visibleYDomain = yDomain.range
        } else {
            visibleYDomain = nil
        }
        cursorX = nil
        cancelDrags()
    }

    /// Shifts the visible y range by `delta`, keeping it inside the data.
    private func shiftYDomain(by delta: Double, within yDomain: YDomain) {
        let current = visibleYDomain ?? yDomain.range
        var lower = current.lowerBound + delta
        var upper = current.upperBound + delta
        if lower < yDomain.min {
            upper += yDomain.min - lower
            lower = yDomain.min
        }
        if upper > yDomain.max {
            lower -= upper - yDomain.max
            upper = yDomain.max
        }
        visibleYDomain = normalizedRange(
            lower: Swift.max(lower, yDomain.min),
            upper: Swift.min(upper, yDomain.max),
            fallback: yDomain.range
        )
    }

    /// Normalizes numeric bounds into a safe non-degenerate ClosedRange.
    private func normalizedRange(lower: Double, upper: Double, fallback: ClosedRange<Double>) -> ClosedRange<Double> {
        guard lower.isFinite, upper.isFinite else { return fallback }

        var low = lower
        var high = upper
        if low > high {
            swap(&low, &high)
        }

        let fallbackSpan = max(fallback.upperBound - fallback.lowerBound, 1e-9)
        // Small next to the span, because channels recorded far apart make for a long one,
        // but always something a Double can tell apart at this distance from zero.
        let minSpan = max(fallbackSpan * 1e-12, max(abs(low), abs(high)).ulp * 4, 1e-12)
        let span = high - low
        if !span.isFinite {
            return fallback
        }
        if span < minSpan {
            let mid = (low + high) * 0.5
            low = mid - minSpan * 0.5
            high = mid + minSpan * 0.5
        }

        if !low.isFinite || !high.isFinite || low > high {
            return fallback
        }
        return low...high
    }
}

#if os(iOS)
/// Reports where a finger or Pencil is, from the moment it touches until it lifts.
///
/// A trackpad or mouse press is deliberately not recognised: those pointers move the
/// cursor by hovering, and the chart's own drag gesture covers a held button.
private struct TDMSCursorTouchGesture: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let onMove: (CGPoint) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// Lets a pinch zoom the chart even though its first finger moved the cursor.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            other is UIPinchGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0
        recognizer.allowedTouchTypes = [UITouch.TouchType.direct, .pencil]
            .map { NSNumber(value: $0.rawValue) }
        recognizer.delegate = context.coordinator
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        // With a second finger down this is a pinch, and the midpoint is not a position.
        guard recognizer.numberOfTouches == 1,
              recognizer.state == .began || recognizer.state == .changed else { return }
        onMove(context.converter.localLocation)
    }
}
#endif

enum TDMSDownsampler {
    /// Reduces point count via stride sampling for chart rendering performance.
    static func sample(_ data: TDMSChannelData, maxPoints: Int) -> TDMSChannelData {
        let count = data.values.count
        guard count > maxPoints else { return data }

        let stride = max(1, count / maxPoints)
        var values: [Double] = []
        var times: [Double]? = data.times != nil ? [] : nil
        values.reserveCapacity(count / stride + 1)
        times?.reserveCapacity(count / stride + 1)

        var index = 0
        while index < count {
            values.append(data.values[index])
            if let timeValues = data.times {
                times?.append(timeValues[index])
            }
            index += stride
        }

        return TDMSChannelData(channelID: data.channelID, values: values, stringValues: nil, times: times)
    }
}
