import BinManCore
import SwiftUI

/// The "Moved out" bin's list: one section per removed app, what it would make again first, then its
/// data, then what macOS guards. Nothing starts ticked, and "Put the crumbs out" never takes data.
struct MovedOutList: View {
    let result: ScanResult

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            list
            Text(Voice.MovedOut.unplugged)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
        }
    }

    @ViewBuilder private var list: some View {
        let groups = result.leftoverGroups
        if groups.isEmpty {
            ContentUnavailableView {
                Label("Nothing listed", systemImage: "shippingbox")
            } description: {
                Text(result.note ?? Voice.MovedOut.cantTell(nil))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("moved-out-empty")
        } else {
            List {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.rebuildable) { ItemRow(item: $0, category: result.category) }
                        if !group.data.isEmpty {
                            Text("Its data: what you made or set up in it. Tick these one at a time.")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(group.data) { ItemRow(item: $0, category: result.category) }
                        }
                        ForEach(group.held) { HeldLeftoverRow(item: $0) }
                    } header: {
                        MovedOutHeader(group: group, category: result.category)
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }
}

/// A removed app's heading: its name and id, when anything of it last changed, its total.
private struct MovedOutHeader: View {
    @Environment(BinManModel.self) private var model
    let group: ScanResult.LeftoverGroup
    let category: CleanupCategory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(group.name).fontWeight(.semibold)
                    if group.totalBytes > 0 {
                        Text(group.totalBytes.sizeLabel).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 4) {
                    Text(group.app).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                    if let changed = group.lastChanged {
                        Text("· last changed \(ProjectActivity.ago(changed))").font(.caption).lineLimit(1).layoutPriority(1)
                    }
                }
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(group.name), no longer installed, \(group.totalBytes.sizeLabel)\(group.lastChanged.map { ", last changed \(ProjectActivity.ago($0))" } ?? "")")
            .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Keep these") { model.keepLeftovers(group) }
                .buttonStyle(.link)
                .font(.caption)
                .fixedSize()
                .help("Never suggest anything \(group.name) left again")
                .accessibilityLabel("Keep everything \(group.name) left")
            if !group.rebuildable.isEmpty {
                PutAllButton(items: group.rebuildable, category: category, crumbsOnly: true)
                    .buttonStyle(.link)
                    .font(.caption)
                    .fixedSize()
            }
        }
    }
}

/// What a row is and when it changed: "Caches · changed 2 years ago".
struct MovedOutCaption: View {
    let leftover: ScanItem.LeftoverDetail
    let modified: Date?

    var body: some View {
        Text(leftover.kind.title + (modified.map { " · changed \(ProjectActivity.ago($0))" } ?? ""))
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

/// Found but not offered: no checkbox, and why.
private struct HeldLeftoverRow: View {
    let item: ScanItem

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.hold == .needsFullDiskAccess ? "lock.shield" : "lock")
                .foregroundStyle(.secondary)
                .frame(width: 20)
                // Under the other rows' icons: it has no checkbox.
                .padding(.leading, 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text("\(item.leftover?.kind.title ?? "") · \(item.hold == .needsFullDiskAccess ? "macOS guards this; Bin Man needs Full Disk Access" : item.hold == .holdsPrivate ? "has something private inside, so it's left alone" : "belongs to the system")")
                    .font(.caption)
                    .lineLimit(1)
            }
            Spacer()
            Text(item.hold == .needsFullDiskAccess ? "Size unknown" : item.bytes.sizeLabel).font(.caption)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        }
    }
}
