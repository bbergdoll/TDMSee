import SwiftUI

struct TDMSTableView: View {
    @ObservedObject var viewModel: TDMSViewModel
    @AppStorage(TDMSRowLabel.settingKey) private var rowLabel = TDMSRowLabel.index
    @AppStorage(TDMSTimeZone.settingKey) private var timeZone = TDMSTimeZone.utc
    @AppStorage(TDMSNumberFormat.fullPrecisionKey) private var fullPrecision = false

    /// The number of loaded samples in the longest of `channels`.
    private func rowCount(of channels: [TDMSChannel]) -> Int {
        channels
            .compactMap { channel in
                guard let data = viewModel.channelData[channel.id] else { return nil }
                let stringCount = data.stringValues?.count ?? 0
                return max(data.values.count, stringCount)
            }
            .max() ?? 0
    }

    var body: some View {
        let channels = viewModel.filteredSelectedChannels
        let groups = TDMSColumnGroup.groups(for: channels, labelledBy: rowLabel)
        let groupRowCounts = groups.map { rowCount(of: $0.channels) }
        let rowCount = groupRowCounts.max() ?? 0
        let dataMap = viewModel.channelData

        // Header and rows share ONE horizontal scroll view, so they cannot drift apart:
        // scrolling sideways moves both because they are the same scrolling content.
        // Vertical scrolling happens in the inner scroll view, which keeps the header
        // pinned and the rows lazy.
        //
        // Being inside a scroll view also means the header's fixed-width columns no
        // longer impose their total width on this pane — that demand used to grow by a
        // column per selected channel, and the split view paid for it by squeezing the
        // sidebar past its minimum.
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                TDMSTableHeader(groups: groups, groupNames: groupNames(for: channels),
                                timeZone: timeZone, rowLabel: $rowLabel, fullPrecision: $fullPrecision)
                    .glassEffect(in: Rectangle())
                Divider()

                // NOTE: Do NOT use LazyVStack(pinnedViews: [.sectionHeaders]).
                // Pinned section headers force SwiftUI to eagerly instantiate every row
                // so it can compute total content height — defeating lazy loading
                // entirely and causing ~3 GB of view state for a 100 k-row table.
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<rowCount, id: \.self) { index in
                            makeRow(index: index, groups: groups, groupRowCounts: groupRowCounts, dataMap: dataMap)
                        }
                    }
                    // `ForEach` over a range is documented as being for *constant* data:
                    // when the row count or the set of columns changes, SwiftUI is free
                    // to keep rows it has already built, which leaves rows from the
                    // previous selection on screen next to rows from the new one.
                    // Re-identifying the list whenever its shape changes forces a clean
                    // rebuild.
                    .id(layoutIdentity(groups: groups, rowCount: rowCount))
                }
                // Anchor short content at the top so a single-row channel doesn't
                // appear at the bottom of the scroll area (macOS NSScrollView default).
                .defaultScrollAnchor(.topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Group name for each column. Channels in different groups often share a name
    /// (VBatt under DUT1 and DUT2), so the header has to say which group each is from.
    private func groupNames(for channels: [TDMSChannel]) -> [UUID: String] {
        var names: [UUID: String] = [:]
        for channel in channels {
            names[channel.id] = viewModel.groupName(forChannelID: channel.id)
        }
        return names
    }

    /// Identifies the *shape* of the table — how many rows, which columns, and what the
    /// rows are labelled with.
    private func layoutIdentity(groups: [TDMSColumnGroup], rowCount: Int) -> Int {
        var hasher = Hasher()
        hasher.combine(rowCount)
        hasher.combine(timeZone)
        hasher.combine(fullPrecision)
        for group in groups {
            hasher.combine(group.times)
            for channel in group.channels {
                hasher.combine(channel.id)
            }
        }
        return hasher.finalize()
    }

    private func makeRow(
        index: Int,
        groups: [TDMSColumnGroup],
        groupRowCounts: [Int],
        dataMap: [UUID: TDMSChannelData]
    ) -> TDMSTableRow {
        var cells: [TDMSTableRow.Cell] = []
        for (group, groupRowCount) in zip(groups, groupRowCounts) {
            // Each group's labels stop with its longest channel.
            cells.append(.init(
                text: index < groupRowCount
                    ? group.times.text(forSample: viewModel.readStartIndex + index, in: timeZone)
                    : "",
                width: TDMSTableColumn.width(of: group.times.kind, in: timeZone),
                isRowLabel: true
            ))
            for channel in group.channels {
                var text = ""
                var stored: String?
                var isNumber = false
                if let series = dataMap[channel.id] {
                    if let seriesText = series.text(at: index, in: timeZone) {
                        text = seriesText
                    } else if index < series.values.count {
                        let value = series.values[index]
                        text = series.format.text(for: value, fullPrecision: fullPrecision)
                        stored = series.format.storedText(for: value, shownAs: text)
                        isNumber = true
                    }
                }
                cells.append(.init(text: text,
                                   width: TDMSTableColumn.width(of: channel, in: timeZone),
                                   isRowLabel: false,
                                   isNumber: isNumber,
                                   stored: stored))
            }
        }
        // With several label columns, tell them apart from the values around them.
        return TDMSTableRow(cells: cells, dimsRowLabels: groups.count > 1)
    }
}

/// Column widths, not counting the padding. Shared by the header and the rows, which have
/// to agree.
enum TDMSTableColumn {
    static func width(of rowLabel: TDMSRowLabel, in zone: TDMSTimeZone) -> CGFloat {
        switch rowLabel {
        case .index:       return 80
        case .elapsedTime: return 120
        // Local times end in their UTC offset.
        case .dateTime:    return zone == .local ? 230 : 185
        }
    }

    static func width(of channel: TDMSChannel, in zone: TDMSTimeZone) -> CGFloat {
        channel.dataType == .timestamp && zone == .local ? 210 : 160
    }
}

struct TDMSTableHeader: View {
    let groups: [TDMSColumnGroup]
    var groupNames: [UUID: String] = [:]
    let timeZone: TDMSTimeZone
    @Binding var rowLabel: TDMSRowLabel
    @Binding var fullPrecision: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(groups.indices, id: \.self) { index in
                rowLabelHeader(for: groups[index])

                ForEach(groups[index].channels) { channel in
                    channelHeader(for: channel)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6)
    }

    /// Says what the row labels are, and offers the alternatives.
    private func rowLabelHeader(for group: TDMSColumnGroup) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Menu {
                rowLabelChoices
                Divider()
                Toggle("Always Show Full Precision", isOn: $fullPrecision)
            } label: {
                Text(group.times.kind.label)
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Show each row's index or time, and how precise the numbers are")

            if let rate = group.rate {
                Text(String(format: "%.2f Hz", rate))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let note = group.note {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: TDMSTableColumn.width(of: group.times.kind, in: timeZone), alignment: .leading)
        .padding(.horizontal, 8)
    }

    /// The kinds of row label, with a check mark on the one in use, and why any of them
    /// is unavailable.
    @ViewBuilder
    private var rowLabelChoices: some View {
        let channels = groups.flatMap(\.channels)
        let shown = rowLabel.available(for: channels)
        ForEach(TDMSRowLabel.allCases, id: \.self) { choice in
            Toggle(choice.label, isOn: Binding(
                get: { shown == choice },
                set: { if $0 { rowLabel = choice } }
            ))
            .disabled(choice.available(for: channels) != choice)
        }
        if TDMSRowLabel.elapsedTime.available(for: channels) != .elapsedTime {
            Text("The channels shown have no sample rate.")
        } else if TDMSRowLabel.dateTime.available(for: channels) != .dateTime {
            Text("The channels shown have no start time.")
        }
    }

    private func channelHeader(for channel: TDMSChannel) -> some View {
        // Over the values, which are on the right when they are numbers.
        let isText = channel.dataType == .string || channel.dataType == .timestamp
        return VStack(alignment: isText ? .leading : .trailing, spacing: 2) {
            // Group above the channel name, styled like the unit line so the
            // channel name stays the prominent label. A blank placeholder keeps
            // every header the same height, as with the unit below.
            Text(groupNames[channel.id] ?? " ")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Text(channel.name)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.tail)
            // A blank placeholder where there is no unit: without it a unitless
            // channel's header is one line shorter than its neighbours, and its
            // colour block visibly fails to fill the row.
            Text(channel.unit ?? " ")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: TDMSTableColumn.width(of: channel, in: timeZone), alignment: isText ? .leading : .trailing)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        // Stretch to the tallest header so every colour block is the same size.
        .frame(maxHeight: .infinity, alignment: .top)
        .background(channel.color.opacity(0.12))
    }
}

struct TDMSTableRow: View {
    struct Cell {
        let text: String
        let width: CGFloat
        let isRowLabel: Bool
        /// Numbers sit on the right, so that a column's decimal points line up.
        var isNumber = false
        /// The number as stored, when `text` is rounded.
        var stored: String? = nil
    }

    let cells: [Cell]
    let dimsRowLabels: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(cells.indices, id: \.self) { index in
                let cell = cells[index]
                Text(cell.text)
                    .font(cell.isNumber ? .caption.monospacedDigit() : .caption)
                    .foregroundStyle(cell.isRowLabel && dimsRowLabels ? .secondary : .primary)
                    .frame(width: cell.width, alignment: cell.isNumber ? .trailing : .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .offersStoredValue(cell.stored)
            }
        }
        .background(Color.primary.opacity(0.03))
        .overlay(Divider(), alignment: .bottom)
    }
}
