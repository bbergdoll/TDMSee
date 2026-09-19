import SwiftUI
import UniformTypeIdentifiers

struct TDMSMainView: View {
    @ObservedObject var viewModel: TDMSViewModel
    @State private var isShowingAlert = false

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
            .navigationSplitViewColumnWidth(min: 380, ideal: 760)
    }

    private var inspectorColumn: some View {
        TDMSInspectorView(viewModel: viewModel)
            // 380 rather than a rounder number: metadata rows are a label on the left and
            // a right-aligned value, and below about this width the longer property names
            // start colliding with their values.
            .navigationSplitViewColumnWidth(min: 240, ideal: 380)
    }

    var body: some View {
        NavigationSplitView {
            sidebarColumn
        } content: {
            contentColumn
        } detail: {
            inspectorColumn
        }
        .navigationTitle("")
        .toolbar { toolbarContent }
        .fileImporter(
            isPresented: $viewModel.showFileImporter,
            allowedContentTypes: [UTType(filenameExtension: "tdms") ?? .data],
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

                Button {
                    viewModel.makeExportDocument()
                    viewModel.isExporterPresented = true
                } label: {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])

            }
        }

        ToolbarItem(placement: .primaryAction) {
            // Nothing to filter until a file is open, and the same guard is already on
            // the view picker and the export button above.
            if viewModel.tdmsFile != nil {
                TextField("Channel Filter (e.g. CAN*)", text: $viewModel.searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 260)
            }
        }
    }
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
