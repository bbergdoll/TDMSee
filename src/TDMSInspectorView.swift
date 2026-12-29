import SwiftUI

struct TDMSInspectorView: View {
    @ObservedObject var viewModel: TDMSViewModel
    @AppStorage(TDMSTimeZone.settingKey) private var timeZone = TDMSTimeZone.utc
    @AppStorage(TDMSNumberFormat.fullPrecisionKey) private var fullPrecision = false
    @State private var showFileProperties = false
    @State private var showChannelMetadata = true

    var body: some View {
        List {
            if let file = viewModel.tdmsFile {
                if !file.properties.isEmpty {
                    Section {
                        DisclosureGroup("File Properties", isExpanded: $showFileProperties) {
                            ForEach(file.properties) { property in
                                PropertyRow(property: property, timeZone: timeZone, fullPrecision: fullPrecision)
                            }
                        }
                    }
                }

                if viewModel.filteredSelectedChannels.isEmpty {
                    Section {
                        DisclosureGroup("Channel Metadata", isExpanded: $showChannelMetadata) {
                            Text("No selected channels match the current filter.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Section {
                        DisclosureGroup("Channel Metadata", isExpanded: $showChannelMetadata) {
                            ForEach(viewModel.filteredSelectedChannels) { channel in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(channel.name)
                                        .font(.headline)

                                    if let description = channel.description, !description.isEmpty {
                                        Text(description)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    if let unit = channel.unit {
                                        DetailRow(label: "Unit", value: unit)
                                    }
                                    DetailRow(label: "Data Type", value: channel.dataType.rawValue)
                                    DetailRow(label: "Samples",
                                              value: channel.dataCountIsEstimated
                                                  ? "~\(channel.dataCount) (still indexing)"
                                                  : "\(channel.dataCount)")

                                    if let sampleRate = channel.sampleRate {
                                        DetailRow(label: "Sample Rate", value: String(format: "%.2f Hz", sampleRate))
                                    }

                                    if let stats = viewModel.statistics(for: channel.id),
                                       let format = viewModel.channelData[channel.id]?.format {
                                        Divider().padding(.vertical, 2)
                                        DetailRow(label: "Min", value: format.text(for: stats.min, fullPrecision: fullPrecision))
                                        DetailRow(label: "Max", value: format.text(for: stats.max, fullPrecision: fullPrecision))
                                        DetailRow(label: "Mean", value: format.derivedText(for: stats.mean, fullPrecision: fullPrecision))
                                        DetailRow(label: "Std Dev", value: format.derivedText(for: stats.stdDev, fullPrecision: fullPrecision))
                                    }

                                    if !channel.properties.isEmpty {
                                        Divider().padding(.vertical, 2)
                                        ForEach(channel.properties) { property in
                                            PropertyRow(property: property, timeZone: timeZone, fullPrecision: fullPrecision)
                                        }
                                    }
                                }
                                .padding(.vertical, 6)
                            }
                        }
                    }
                }
            } else {
                ContentUnavailableView("No File Loaded", systemImage: "info.circle", description: Text("Open a TDMS file to inspect metadata."))
            }
        }
        .listStyle(.sidebar)
    }
}

/// A property stored in the file. A rounded number offers the stored one as well.
private struct PropertyRow: View {
    let property: TDMSProperty
    let timeZone: TDMSTimeZone
    let fullPrecision: Bool

    var body: some View {
        let text = property.text(in: timeZone, fullPrecision: fullPrecision)
        let row = DetailRow(label: property.name, value: text, wraps: property.timestamp != nil)
        row.offersStoredValue(property.double != nil && text != property.value ? property.value : nil)
    }
}

extension View {
    /// Shows the number a file stores when pointed at, and a command to copy it. Does
    /// nothing when `stored` is nil: the number is already shown in full.
    @ViewBuilder
    func offersStoredValue(_ stored: String?) -> some View {
        if let stored {
            contentShape(Rectangle())
                .help("Stored as \(stored)")
                .contextMenu {
                    Section(stored) {
                        Button("Copy Stored Value", systemImage: "doc.on.doc") {
                            copyToPasteboard(stored)
                        }
                    }
                }
        } else {
            self
        }
    }

    private func copyToPasteboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

struct DetailRow: View {
    let label: String
    let value: String
    /// Shows all of the value on as many lines as it needs. For timestamps, whose UTC
    /// offset comes last and would be cut off first.
    var wraps = false
    /// One line on the Mac, where the sidebar list style sets it.
    @Environment(\.lineLimit) private var lineLimit

    var body: some View {
        HStack(alignment: .top) {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
                .lineLimit(wraps ? nil : lineLimit)
        }
        .font(.caption)
    }
}
