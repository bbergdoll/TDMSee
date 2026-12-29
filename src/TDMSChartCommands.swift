import Foundation

enum TDMSChartSettings {
    // UserDefaults keys for global chart behavior toggles.
#if os(macOS)
    static let cursorEnabledKey = "tdms.chart.cursorEnabled"
#endif
    static let zoomModeKey     = "tdms.chart.zoomMode"
    static let chartStyleKey   = "tdms.chart.style"
    static let chartToolKey     = "tdms.chart.tool"
    static let zoomDirectionKey = "tdms.chart.zoomDirection"
}

extension Notification.Name {
    // Chart command notifications used by menu items and toolbar actions.
    static let tdmsChartZoomIn = Notification.Name("tdms.chart.zoomIn")
    static let tdmsChartZoomOut = Notification.Name("tdms.chart.zoomOut")
    static let tdmsChartResetZoom = Notification.Name("tdms.chart.resetZoom")
    static let tdmsChartUndoZoom = Notification.Name("tdms.chart.undoZoom")
    static let tdmsChartRedoZoom = Notification.Name("tdms.chart.redoZoom")
}
