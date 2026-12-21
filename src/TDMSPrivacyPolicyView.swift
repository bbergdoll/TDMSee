//
//  TDMSPrivacyPolicyView.swift
//  TDMSee
//

import SwiftUI

/// Shows the privacy policy bundled with the app.
///
/// The text ships inside the app rather than behind a web link so it can be read offline
/// and always matches the installed version. `PrivacyPolicy.md` is the only copy: the
/// README links to that same file.
struct TDMSPrivacyPolicyView: View {
    @Environment(\.dismiss) private var dismiss
    private let blocks = PolicyBlock.load()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .title(let text):
                            Text(text)
                                .font(.title.bold())
                                .accessibilityAddTraits(.isHeader)
                        case .heading(let text):
                            Text(text)
                                .font(.headline)
                                .padding(.top, 8)
                                .accessibilityAddTraits(.isHeader)
                        case .bullet(let text):
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("•").accessibilityHidden(true)
                                Text(text)
                            }
                        case .paragraph(let text):
                            Text(text)
                        }
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
#if os(macOS)
        .frame(width: 540, height: 600)
#endif
    }
}

/// One line of the policy. The file uses only headings, bullets and plain paragraphs,
/// each on a single line, so there is no need for a general Markdown parser.
private enum PolicyBlock {
    case title(String)
    case heading(String)
    case bullet(String)
    case paragraph(String)

    static func load() -> [PolicyBlock] {
        guard let url = Bundle.main.url(forResource: "PrivacyPolicy", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("PrivacyPolicy.md is missing from the app bundle")
            return [.paragraph("The privacy policy could not be loaded.")]
        }
        return text.split(whereSeparator: \.isNewline).map { line in
            if line.hasPrefix("## ") { return .heading(String(line.dropFirst(3))) }
            if line.hasPrefix("# ") { return .title(String(line.dropFirst(2))) }
            if line.hasPrefix("- ") { return .bullet(String(line.dropFirst(2))) }
            return .paragraph(String(line))
        }
    }
}
