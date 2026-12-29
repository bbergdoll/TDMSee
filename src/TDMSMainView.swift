import SwiftUI
import UniformTypeIdentifiers

struct TDMSMainView: View {
    @ObservedObject var viewModel: TDMSViewModel
    @AppStorage(TDMSTimeZone.settingKey) private var timeZone = TDMSTimeZone.utc
    @AppStorage(TDMSRowLabel.settingKey) private var rowLabel = TDMSRowLabel.index
    @State private var isShowingAlert = false
    /// The metadata inspector is a pop-out trailing panel rather than a fixed third
    /// column, so it can be dismissed to give the table/graph the full width and
    /// re-summoned from the toolbar.
#if os(macOS)
    /// Persisted so the choice survives relaunch.
    @AppStorage("inspectorPresented") private var showInspector = true
#else
    /// Set from the iPad's orientation (see `applyOrientationLayout`), so it starts hidden
    /// rather than flashing up, or staying up, on a portrait launch.
    @State private var showInspector = false
#endif
    /// Keeps the Channels sidebar on screen. On iPad it is forced open so the channel
    /// list is always available rather than collapsing to an overlay.
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
#if os(iOS)
    /// Last measured window shape, so a file open can re-apply the orientation layout.
    @State private var isLandscape = false
#endif

    // Break out columns to reduce type-checker work
    // These minimums are what the split view will not go below, so together they set the
    // narrowest usable window. Keeping their sum modest means a smaller window shrinks
    // the panes instead of clipping their contents.
    private var sidebarColumn: some View {
        TDMSidebarView(viewModel: viewModel)
            .navigationSplitViewColumnWidth(min: 200, ideal: 320)
    }

    private var contentColumn: some View {
        TDMSDetailView(viewModel: viewModel)
#if os(macOS)
            .navigationSplitViewColumnWidth(min: 380, ideal: 760)
#else
            // Wide enough for the toolbar below. In a narrower window the channel list
            // floats over this column instead of squeezing it until the buttons overlap.
            .navigationSplitViewColumnWidth(min: 460, ideal: 760)
            // macOS surfaces every control in the unified window title bar. iPad has no
            // such bar, so the essential actions live in this column's navigation bar.
            .toolbar { iOSToolbarContent }
#endif
    }

    private var inspectorColumn: some View {
        TDMSInspectorView(viewModel: viewModel)
            // Metadata rows are a label on the left and a right-aligned value; below about
            // 220pt the longer property names start colliding with their values. The ideal
            // is deliberately narrow — the inspector is a sidecar to the data, not a peer
            // of it — with room to drag wider when a value needs it.
            .inspectorColumnWidth(min: 220, ideal: 260, max: 420)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebarColumn
        } detail: {
            contentColumn
        }
        .inspector(isPresented: $showInspector) {
            inspectorColumn
        }
        .navigationTitle("")
#if os(macOS)
        .toolbar { toolbarContent }
#endif
#if os(iOS)
        // Channels stay visible; the metadata inspector follows the iPad's orientation —
        // hidden in portrait to give the table/graph full width, shown in landscape where
        // there is room for both. The probe lives in a background layer so measuring the
        // window does not affect the split view's own layout.
        .background { orientationProbe }
        // A freshly opened file starts from the default layout. Without this, whatever
        // the panes were doing beforehand carries over, and in portrait a new user could
        // be left looking at the metadata inspector with the channel list hidden, with
        // no hint that channels are where to start.
        .onChange(of: viewModel.tdmsFile?.url) { _, url in
            if url != nil { applyOrientationLayout() }
        }
#endif
        .fileImporter(
            isPresented: $viewModel.showFileImporter,
            allowedContentTypes: [.tdms],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    viewModel.openFile(url: url)
                }
            case .failure(let error):
                viewModel.error = TDMSReaderError.ioFailure(error.localizedDescription)
            }
        }
        .fileExporter(
            isPresented: $viewModel.isExporterPresented,
            document: viewModel.exportDocument,
            contentType: .commaSeparatedText,
            defaultFilename: "tdms-export.csv"
        ) { result in
            if case .failure(let error) = result {
                viewModel.error = TDMSReaderError.ioFailure(error.localizedDescription)
            }
        }
        .sheet(isPresented: $viewModel.showPrivacyPolicy) {
            TDMSPrivacyPolicyView()
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.error != nil },
            set: { if !$0 { viewModel.error = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            if let error = viewModel.error {
                VStack(alignment: .leading, spacing: 8) {
                    Text(error.localizedDescription)
                    if let suggestion = error.recoverySuggestion {
                        Text(suggestion)
                    }
                }
            }
        }

    }

#if os(iOS)
    /// Measures the window's aspect ratio (in a background layer, so it does not disturb
    /// the split view) and applies the orientation-based default layout.
    private var orientationProbe: some View {
        GeometryReader { geo in
            Color.clear
                .onAppear {
                    isLandscape = geo.size.width > geo.size.height
                    applyOrientationLayout()
                }
                .onChange(of: geo.size.width > geo.size.height) { _, landscape in
                    isLandscape = landscape
                    applyOrientationLayout()
                }
        }
        // The keyboard shortens the space on offer, which would read as a rotation to
        // landscape and pop the inspector open while typing in the channel filter.
        .ignoresSafeArea(.keyboard)
    }

    /// iPad default layout: Channels always shown; metadata inspector shown only in
    /// landscape. A manual toggle still overrides until the next rotation or file open.
    private func applyOrientationLayout() {
        columnVisibility = .all
        showInspector = isLandscape
    }

    /// Compact iPad toolbar. The macOS `toolbarContent` packs the file-info block into
    /// the unified title bar; it doesn't fit an iPad column nav bar, so here the
    /// essentials are split into leading/centered/trailing slots.
    @ToolbarContentBuilder
    private var iOSToolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                viewModel.showFileImporter = true
            } label: {
                Label("Open", systemImage: "folder")
            }
        }

        if viewModel.tdmsFile != nil {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $viewModel.viewMode) {
                    Text("Table").tag(TDMSViewMode.table)
                    Text("Graph").tag(TDMSViewMode.graph)
                }
                .pickerStyle(.segmented)
                .frame(width: 200)
            }

            ToolbarItem(placement: .topBarTrailing) {
                timeZoneMenu
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    viewModel.makeExportDocument()
                    viewModel.isExporterPresented = true
                } label: {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
            }
        }

        ToolbarItem(placement: .topBarTrailing) {
            inspectorToggle
        }
    }
#endif

    /// Whether the table's first column is showing dates. The chosen row label falls back
    /// to another when the selected channels have no start time, so ask what is shown.
    private var showsDates: Bool {
        viewModel.viewMode == .table
            && rowLabel.available(for: viewModel.filteredSelectedChannels) == .dateTime
    }

    /// Chooses the zone timestamps are shown and exported in. Shared by both platforms.
    /// It names the zone while the table's first column shows dates, and is otherwise a
    /// disabled clock.
    private var timeZoneMenu: some View {
        Menu {
            Picker("Time Zone", selection: $timeZone) {
                ForEach(TDMSTimeZone.allCases, id: \.self) { zone in
                    Text(zone.label).tag(zone)
                }
            }
            .pickerStyle(.inline)
        } label: {
            if showsDates {
#if os(macOS)
                Label(timeZone.shortLabel, systemImage: "clock")
                    .labelStyle(.titleAndIcon)
#else
                // An iPad toolbar reduces a label to its icon whatever its style.
                Text(timeZone.shortLabel)
#endif
            } else {
                Label("Time Zone", systemImage: "clock")
                    .labelStyle(.iconOnly)
            }
        }
        .disabled(!showsDates)
        .help(showsDates
              ? "Time zone for timestamps: \(timeZone.label)"
              : "Show Date and Time in the table's first column to choose a time zone")
        .accessibilityLabel("Time Zone")
        .accessibilityValue(timeZone.label)
    }

    /// Shows/hides the metadata inspector pop-out. Shared by both platforms.
    private var inspectorToggle: some View {
        Button {
            showInspector.toggle()
        } label: {
            Label("Inspector", systemImage: "sidebar.trailing")
        }
        .help("Show or hide the metadata inspector")
    }

#if os(macOS)
    // Extract toolbar to help type-checker
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                viewModel.showFileImporter = true
            } label: {
                Label("Open", systemImage: "folder")
            }
            .keyboardShortcut("o", modifiers: [.command])

            if viewModel.tdmsFile != nil {
                Button {
                    viewModel.makeExportDocument()
                    viewModel.isExporterPresented = true
                } label: {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            }

            if let file = viewModel.tdmsFile {
                TDMSFileInfoView(
                    file: file,
                    progress: viewModel.progress,
                    isLoading: viewModel.showsLoadIndicator,
                    loadingStatus: viewModel.loadingStatus
                )
            } else if viewModel.isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(viewModel.loadingStatus.isEmpty ? "Loading…" : viewModel.loadingStatus)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 20)
            }
        }

        ToolbarItemGroup(placement: .automatic) {
            if viewModel.tdmsFile != nil {
                Picker("View", selection: $viewModel.viewMode) {
                    Text("Table").tag(TDMSViewMode.table)
                    Text("Graph").tag(TDMSViewMode.graph)
                }
                .pickerStyle(.segmented)

                timeZoneMenu
            }

            inspectorToggle
                .keyboardShortcut("i", modifiers: [.command, .option])
        }
    }
#endif
}


struct TDMSFileInfoView: View {
    let file: TDMSFile
    let progress: Double
    let isLoading: Bool
    var loadingStatus: String = ""

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 2) {
                Text(file.displayName)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(ByteCountFormatter.string(fromByteCount: file.sizeBytes, countStyle: .file)) • \(file.groups.count) groups • \(file.channelCount) channels")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if isLoading {
                VStack(alignment: .leading, spacing: 4) {
                    if !loadingStatus.isEmpty {
                        Text(loadingStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    ProgressView(value: progress > 0 ? progress : nil)
                        .progressViewStyle(.linear)
                        .frame(width: 200)
                        .tint(.accentColor)
                }
            }
        }
        .padding(.horizontal, 20)
    }
}
