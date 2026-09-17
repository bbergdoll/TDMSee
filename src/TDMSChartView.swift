import SwiftUI
import Charts
#if os(macOS)
import AppKit
#endif

struct TDMSChartView: View {
    @ObservedObject var viewModel: TDMSViewModel
    @State private var cursorX: Double?

    var body: some View {
        let channels = viewModel.filteredSelectedChannels
        let unitTitle: String = {
            let units = Set(channels.map { $0.unit ?? "Unitless" })
            if units.count == 1, let only = units.first { return only }
            return "Mixed Units"
        }()

        VStack(alignment: .leading, spacing: 24) {
            TDMSUnitChart(
                unit: unitTitle,
                channels: channels,
                dataMap: viewModel.channelData,
                cursorX: $cursorX
            )
            .frame(minHeight: 260)
        }
        .padding()
    }
}

struct TDMSUnitChart: View {
    let unit: String
    let channels: [TDMSChannel]
    let dataMap: [UUID: TDMSChannelData]
    @Binding var cursorX: Double?
    @State private var visibleXLength: Double?
    @State private var visibleYDomain: ClosedRange<Double>?
    @State private var scrollX: Double = 0
    @AppStorage(TDMSChartSettings.cursorEnabledKey) private var cursorModeEnabled = false
    @AppStorage(TDMSChartSettings.zoomModeKey)     private var zoomModeRawValue  = TDMSChartZoomMode.xAndY.rawValue
    @AppStorage(TDMSChartSettings.chartStyleKey)   private var chartStyleRawValue = TDMSChartStyle.line.rawValue
    @State private var gestureStartXLength: Double?
    @State private var gestureStartScrollX: Double?
    @State private var gestureStartYDomain: ClosedRange<Double>?
    @State private var yPanStartDomain: ClosedRange<Double>?
    @State private var xPanStartScroll: Double?
    @State private var dragPanAxis: DragPanAxis?
    @State private var isHoveringChart = false
#if os(macOS)
    @State private var scrollEventMonitor: Any?
#endif
    @State private var chartHeight: CGFloat = 320
    @State private var chartWidth: CGFloat = 640

    private enum DragPanAxis {
        case x
        case y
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

            // Determine full data x-extent for this channel.
            let dataMin: Double = hasTimes ? (data.times!.first ?? 0.0) : 0.0
            let dataMax: Double = hasTimes ? (data.times!.last ?? Double(count - 1)) : Double(count - 1)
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
                let x: Double = hasTimes ? data.times![i] : Double(i)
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

            result.append(Series(id: channel.id, name: channel.name, color: channel.color, x: finalX, y: finalY))
        }
        return result
    }

    private struct XDomain {
        let min: Double
        let max: Double
        let length: Double
    }

    private struct YDomain {
        let min: Double
        let max: Double
        let length: Double

        var range: ClosedRange<Double> {
            min...max
        }
    }

    /// Computes the full x-domain directly from raw channel data (not from the downsampled series).
    /// This ensures the domain does not shrink when zoomed in.
    private func fullXDomain() -> XDomain? {
        var minValue = Double.greatestFiniteMagnitude
        var maxValue = -Double.greatestFiniteMagnitude
        for channel in channels {
            guard let data = dataMap[channel.id], !data.values.isEmpty else { continue }
            let count = data.values.count
            if let times = data.times, times.count == count, !times.isEmpty {
                minValue = min(minValue, times.first!)
                maxValue = max(maxValue, times.last!)
            } else {
                minValue = min(minValue, 0.0)
                maxValue = max(maxValue, Double(count - 1))
            }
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
        return YDomain(min: minValue, max: maxValue, length: maxValue - minValue)
    }

    // Legacy helpers kept for cursor readout (operates on the already-built series).
    private func xDomain(for seriesList: [Series]) -> XDomain? {
        var minValue = Double.greatestFiniteMagnitude
        var maxValue = -Double.greatestFiniteMagnitude
        for s in seriesList {
            guard let first = s.x.first, let last = s.x.last else { continue }
            minValue = min(minValue, first)
            maxValue = max(maxValue, last)
        }
        guard minValue.isFinite, maxValue.isFinite, maxValue > minValue else { return nil }
        return XDomain(min: minValue, max: maxValue, length: maxValue - minValue)
    }

    /// Interpolates y for a given x in one series for cursor readout.
    private func yValue(at x: Double, in series: Series) -> Double? {
        guard !series.x.isEmpty, series.x.count == series.y.count else { return nil }
        guard let firstX = series.x.first, let lastX = series.x.last, x >= firstX, x <= lastX else { return nil }

        var low = 0
        var high = series.x.count - 1
        while low < high {
            let mid = (low + high) / 2
            if series.x[mid] < x {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let upper = low
        if upper == 0 { return series.y[0] }
        if upper >= series.x.count { return series.y[series.x.count - 1] }
        let lower = upper - 1
        let x0 = series.x[lower]
        let x1 = series.x[upper]
        if x1 == x0 { return series.y[lower] }

        let ratio = (x - x0) / (x1 - x0)
        return series.y[lower] + ratio * (series.y[upper] - series.y[lower])
    }

    /// Shrinks the visible x-window around the current viewport center.
    private func zoomIn(domain: XDomain) {
        let current = visibleXLength ?? domain.length
        visibleXLength = max(domain.length * 0.01, current * 0.5)
        clampScrollX(to: domain)
    }

    /// Expands the visible x-window up to the full domain.
    private func zoomOut(domain: XDomain) {
        let current = visibleXLength ?? domain.length
        visibleXLength = min(domain.length, current * 2.0)
        clampScrollX(to: domain)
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
    }

    private var headerView: some View {
        HStack {
            Text(unit)
                .font(.headline)
            Spacer()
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

            if let domain {
                HStack(spacing: 8) {
                    Button {
                        cursorModeEnabled.toggle()
                    } label: {
                        Label(cursorModeEnabled ? "Cursor On" : "Cursor Off",
                              systemImage: cursorModeEnabled ? "cursorarrow.motionlines" : "cursorarrow")
                    }
                    Button {
                        zoomOut(domain: domain)
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    Button {
                        zoomIn(domain: domain)
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    Button("Reset") {
                        resetZoom(domain: domain)
                    }
                }
                .buttonStyle(.borderless)
            }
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

        let baseChart = Chart {
            ForEach(chartPoints) { point in
                // Line mark — shown for .line and .lineAndPoints
                if chartStyle == .line || chartStyle == .lineAndPoints {
                    LineMark(
                        x: .value("Time (s)", point.x),
                        y: .value("Y", point.y)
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
        .chartScrollableAxes(.horizontal)
        .chartScrollPosition(x: $scrollX)
        .chartYScale(domain: safeYRange)

        return Group {
            if let visibleXLength {
                baseChart.chartXVisibleDomain(length: visibleXLength)
            } else {
                baseChart
            }
        }
        .onAppear {
            syncVisibleDomain()
            isHoveringChart = true
#if os(macOS)
            installScrollMonitorIfNeeded()
#endif
        }
        .onDisappear {
            isHoveringChart = false
#if os(macOS)
            removeScrollMonitor()
#endif
        }
        .onChange(of: seriesList.count) {
            syncVisibleDomain()
        }
        .onChange(of: seriesIdentity) {
            // Reset viewport when the set of plotted channels changes.
            resetDomainsForCurrentSeries()
        }
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    applyPinchZoom(magnification: value.magnification)
                }
                .onEnded { _ in
                    endPinchZoom()
                }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    // Lock each drag to one axis so x/y pans do not fight.
                    if dragPanAxis == nil {
                        dragPanAxis = abs(value.translation.width) >= abs(value.translation.height) ? .x : .y
                    }
                    switch dragPanAxis {
                    case .x:
                        handleXAxisPan(
                            translationX: value.translation.width,
                            plotWidth: chartWidth
                        )
                    case .y:
                        handleYAxisPan(
                            translationY: value.translation.height,
                            plotHeight: chartHeight
                        )
                    case .none:
                        break
                    }
                }
                .onEnded { _ in
                    yPanStartDomain = nil
                    xPanStartScroll = nil
                    dragPanAxis = nil
                }
        )
        .background(
            GeometryReader { geometry in
                Color.clear
                    .onAppear {
                        chartHeight = geometry.size.height
                        chartWidth = geometry.size.width
                    }
                    .onChange(of: geometry.size.height) {
                        chartHeight = geometry.size.height
                    }
                    .onChange(of: geometry.size.width) {
                        chartWidth = geometry.size.width
                    }
            }
        )
        .chartOverlay { proxy in
            if cursorModeEnabled {
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .simultaneousGesture(
                            SpatialTapGesture()
                                .onEnded { value in
                                    if let plotFrame = proxy.plotFrame {
                                        let origin = geometry[plotFrame].origin
                                        let xLocation = value.location.x - origin.x
                                        if let xValue: Double = proxy.value(atX: xLocation) {
                                            cursorX = xValue
                                        }
                                    }
                                }
                        )
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .tdmsChartZoomIn)) { _ in
            guard let domain else { return }
            zoomIn(domain: domain)
        }
        .onReceive(NotificationCenter.default.publisher(for: .tdmsChartZoomOut)) { _ in
            guard let domain else { return }
            zoomOut(domain: domain)
        }
        .onReceive(NotificationCenter.default.publisher(for: .tdmsChartResetZoom)) { _ in
            guard let domain else { return }
            resetZoom(domain: domain)
        }
        .onChange(of: cursorModeEnabled) {
            if !cursorModeEnabled {
                cursorX = nil
            }
        }
    }

#if os(macOS)
    /// Installs a local scroll-wheel monitor for vertical two-finger Y panning on macOS.
    private func installScrollMonitorIfNeeded() {
        guard scrollEventMonitor == nil else { return }
        // Convert predominantly vertical two-finger scroll gestures into Y-axis panning.
        scrollEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard isHoveringChart else { return event }
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            guard abs(dy) > abs(dx), abs(dy) > 0.01 else { return event }
            handleYAxisScroll(deltaY: dy)
            return nil
        }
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
                ForEach(seriesList) { series in
                    if let y = yValue(at: cursorX, in: series) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(series.color)
                                .frame(width: 8, height: 8)
                            Text(series.name)
                                .font(.caption)
                            Spacer()
                            Text(String(format: "%.6f", y))
                                .font(.caption.monospacedDigit())
                        }
                    }
                }
            }
            .padding(8)
            .glassEffect(in: RoundedRectangle(cornerRadius: 8))
        }
    }

    /// Initializes and clamps visible chart domains after data/series changes.
    private func syncVisibleDomain() {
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

    /// Applies pinch zoom according to the current zoom mode (x-only or x+y).
    private func applyPinchZoom(magnification: CGFloat) {
        guard let xDomain = domain, let yDomain = yDomain else { return }
        let rawScale = Double(magnification)
        guard rawScale.isFinite, rawScale > 0 else { return }
        let scale = max(0.25, min(4.0, rawScale))
        let zoomMode = TDMSChartZoomMode(rawValue: zoomModeRawValue) ?? .xAndY

        if gestureStartXLength == nil {
            gestureStartXLength = visibleXLength ?? xDomain.length
            gestureStartScrollX = scrollX
            gestureStartYDomain = visibleYDomain ?? yDomain.range
        }

        guard let startXLength = gestureStartXLength,
              let startScrollX = gestureStartScrollX,
              let startYDomain = gestureStartYDomain else {
            return
        }

        if zoomMode == .xAxisOnly || zoomMode == .xAndY {
            let minXLength = xDomain.length * 0.005
            let newXLength = min(max(startXLength / scale, minXLength), xDomain.length)
            let xCenter = startScrollX + startXLength * 0.5
            visibleXLength = newXLength
            scrollX = xCenter - newXLength * 0.5
            clampScrollX(to: xDomain)
        }

        if zoomMode == .xAndY {
            let startYLength = startYDomain.upperBound - startYDomain.lowerBound
            let minYLength = yDomain.length * 0.005
            let newYLength = min(max(startYLength / scale, minYLength), yDomain.length)
            let yCenter = (startYDomain.lowerBound + startYDomain.upperBound) * 0.5
            let lower = yCenter - newYLength * 0.5
            let upper = yCenter + newYLength * 0.5
            visibleYDomain = normalizedRange(lower: lower, upper: upper, fallback: yDomain.range)
            clampYDomain(to: yDomain)
        }
    }

    /// Clears cached pinch-gesture start state.
    private func endPinchZoom() {
        gestureStartXLength = nil
        gestureStartScrollX = nil
        gestureStartYDomain = nil
    }

    /// Resets chart viewport when selected series identity changes.
    private func resetDomainsForCurrentSeries() {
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
        endPinchZoom()
        yPanStartDomain = nil
    }

    /// Pans the y-axis viewport based on drag translation.
    private func handleYAxisPan(translationY: CGFloat, plotHeight: CGFloat) {
        guard let yDomain = yDomain else { return }
        guard plotHeight > 0 else { return }

        if yPanStartDomain == nil {
            let current = visibleYDomain ?? yDomain.range
            let fullSpan = yDomain.max - yDomain.min
            let currentSpan = current.upperBound - current.lowerBound
            if fullSpan > 0, currentSpan >= fullSpan * 0.999 {
                // If fully zoomed out, seed a small inset so Y pan has room to move.
                let inset = fullSpan * 0.05
                yPanStartDomain = (yDomain.min + inset)...(yDomain.max - inset)
                visibleYDomain = yPanStartDomain
            } else {
                yPanStartDomain = current
            }
        }
        guard let startDomain = yPanStartDomain else { return }

        let span = startDomain.upperBound - startDomain.lowerBound
        guard span > 0 else { return }

        let delta = Double(translationY / plotHeight) * span
        var lower = startDomain.lowerBound + delta
        var upper = startDomain.upperBound + delta

        if lower < yDomain.min {
            upper += yDomain.min - lower
            lower = yDomain.min
        }
        if upper > yDomain.max {
            lower -= upper - yDomain.max
            upper = yDomain.max
        }

        visibleYDomain = normalizedRange(lower: lower, upper: upper, fallback: yDomain.range)
    }

    /// Pans the x-axis viewport based on drag translation.
    private func handleXAxisPan(translationX: CGFloat, plotWidth: CGFloat) {
        guard let xDomain = domain else { return }
        let visibleLength = visibleXLength ?? xDomain.length
        guard visibleLength < xDomain.length else { return }
        guard plotWidth > 0 else { return }

        if xPanStartScroll == nil {
            xPanStartScroll = scrollX
        }
        guard let start = xPanStartScroll else { return }

        let delta = Double(translationX / plotWidth) * visibleLength
        scrollX = start - delta
        clampScrollX(to: xDomain)
    }

    /// Pans the y-axis viewport from trackpad/mouse wheel vertical scroll.
    private func handleYAxisScroll(deltaY: CGFloat) {
        guard let yDomain = yDomain else { return }
        let current: ClosedRange<Double>
        if let visible = visibleYDomain {
            current = visible
        } else {
            let inset = max((yDomain.max - yDomain.min) * 0.05, 1e-9)
            current = (yDomain.min + inset)...(yDomain.max - inset)
            visibleYDomain = current
        }

        let span = max(current.upperBound - current.lowerBound, 1e-12)
        let delta = Double(deltaY) * span / 120.0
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
        visibleYDomain = normalizedRange(lower: lower, upper: upper, fallback: yDomain.range)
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
        let minSpan = max(fallbackSpan * 1e-9, 1e-12)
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
