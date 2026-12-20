import AppKit
import BinManCore
import SwiftUI

/// The running version's release notes, as built into the app (scripts/build-app.sh copies
/// `release-notes/<version>.md` to Contents/Resources/WhatsNew.md). Nil in a bare `swift build`.
enum WhatsNewNotes {
    static let current: ReleaseNotes? = {
        guard let url = Bundle.main.url(forResource: "WhatsNew", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return ReleaseNotes.parse(text)
    }()
}

/// Bin Man ▸ What's New: this version's notes, in his words.
struct WhatsNewView: View {
    let notes: ReleaseNotes?
    let version: String?
    @Environment(\.dismiss) private var dismiss

    init(notes: ReleaseNotes? = WhatsNewNotes.current, version: String? = Updater.runningVersion) {
        self.notes = notes
        self.version = version
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                CrabView(mood: .waving)
                    .frame(width: 84, height: 70)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(version.map { "What's new in \($0)" } ?? "What's new")
                        .font(.title2.weight(.semibold))
                    if let headline = notes?.headline, !headline.isEmpty {
                        Text(headline)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let notes {
                        ForEach(Array(notes.items.enumerated()), id: \.offset) { _, item in
                            ItemRow(item: item)
                        }
                        if let closing = notes.closing {
                            Text(closing)
                                .font(.callout)
                                .italic()
                                .foregroundStyle(.secondary)
                                .padding(.top, 2)
                        }
                    } else {
                        Text("The notes for this version aren't in this copy of Bin Man.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
            }
            .frame(maxHeight: 380)
            .fixedSize(horizontal: false, vertical: true)

            Divider()

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(width: 480)
    }

    private struct ItemRow: View {
        let item: ReleaseNotes.Item

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle()
                    .fill(.tint)
                    .frame(width: 5, height: 5)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    .accessibilityHidden(true)
                text
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }

        private var text: Text {
            let body = Text(Self.inline(item.body))
            guard !item.title.isEmpty else { return body }
            return Text(item.title).fontWeight(.semibold) + Text(" ") + body
        }

        /// Inline Markdown only (bold, italics, code, links); anything it can't read stays as written.
        static func inline(_ markdown: String) -> AttributedString {
            (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(markdown)
        }
    }
}

/// Bin Man ▸ What's New (only when this copy has notes).
struct WhatsNewMenuItem: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if WhatsNewNotes.current != nil {
            Button("What's New in Bin Man") {
                openWindow(id: "whatsNew")
                NSApp.activate()
            }
        }
    }
}
