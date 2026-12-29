import SwiftUI

struct TDMSInspectorView: View {
    @ObservedObject var viewModel: TDMSViewModel
    @AppStorage(TDMSTimeZone.settingKey) private var timeZone = TDMSTimeZone.utc
    @State private var showFileProperties = false
    @State private var showChannelMetadata = true

    var body: some View {
        List {
            if let file = viewModel.tdmsFile {
                if !file.properties.isEmpty {
                    Section {
                        DisclosureGroup("File Properties", isExpanded: $showFileProperties) {
                            ForEach(file.properties) { property in
                                PropertyRow(property: property, timeZone: timeZone)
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

                                    if let stats = viewModel.statistics(for: channel.id) {
                                        Divider().padding(.vertical, 2)
                                        DetailRow(label: "Min", value: String(format: "%.4f", stats.min))
                                        DetailRow(label: "Max", value: String(format: "%.4f", stats.max))
                                        DetailRow(label: "Mean", value: String(format: "%.4f", stats.mean))
                                        DetailRow(label: "Std Dev", value: String(format: "%.4f", stats.stdDev))
                                    }

                                    if !channel.properties.isEmpty {
                                        Divider().padding(.vertical, 2)
                                        ForEach(channel.properties) { property in
                                            PropertyRow(property: property, timeZone: timeZone)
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

    var body: some View {
        let text = property.text(in: timeZone)
        let row = DetailRow(label: property.name, value: text, wraps: property.timestamp != nil)
        if property.double != nil, text != property.value {
            row
                .contentShape(Rectangle())
                .help("Stored as \(property.value)")
                .contextMenu {
                    Button("Copy Stored Value (\(property.value))", systemImage: "doc.on.doc") {
                        copy(property.value)
                    }
                }
        } else {
            row
        }
    }

    private func copy(_ text: String) {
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
