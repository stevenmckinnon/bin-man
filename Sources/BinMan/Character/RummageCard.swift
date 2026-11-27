import AppKit
import BinManCore
import QuickLook
import SwiftUI

/// The thing he's holding up: what it is, how big, how old, a peek with Quick Look, and three
/// plain choices. Sits over the street; his line about it is in the speech bubble.
struct RummageCard: View {
    @Environment(BinManModel.self) private var model
    let find: RummageFind
    @State private var preview: URL?

    var body: some View {
        let item = find.item
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                    .resizable()
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(reasonTitle).font(.caption).foregroundStyle(.secondary)
                    Text(item.name)
                        .font(.headline)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(item.url.path)
                    HStack(spacing: 6) {
                        Text(item.bytes.sizeLabel).monospacedDigit()
                        if let modified = item.modified {
                            Text("·")
                            Text("last changed \(modified, format: .relative(presentation: .named))")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    preview = item.url
                } label: {
                    Image(systemName: "eye")
                }
                .buttonStyle(.borderless)
                .help("Quick Look")
                .accessibilityLabel("Quick Look at \(item.name)")
            }
            HStack(spacing: 8) {
                Button("Not now") { model.dismissFind() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Keep") { model.keepFind() }
                    .help("Keep it, and stop suggesting it")
                Button("Put it out") { model.putOutFind() }
                    .buttonStyle(.borderedProminent)
                    .help("Put it on the kerb. Nothing moves until collection.")
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 3)
        .quickLookPreview($preview)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Something the Bin Man found")
    }

    private var reasonTitle: String {
        switch find.reason {
        case .installerForInstalledApp(let app): "An installer for \(app), which you've got"
        case .funnyName: "Found on a rummage"
        case .oldest: "The oldest thing in Downloads"
        case .biggest: "The biggest thing on the street"
        }
    }
}
