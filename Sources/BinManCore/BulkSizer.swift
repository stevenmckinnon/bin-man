import Foundation

/// What something takes up on disk. The only way any bin, drop, proposal, uninstall or head-office
/// tool adds up a folder, and it's the weigh-in's own walk (`DiskSurvey`), so one set of rules holds
/// everywhere: private places are never opened (they're counted in `privatePlaces` and left out),
/// nothing kept in the cloud is listed or downloaded, no other volume is crossed into, and no link
/// is followed.
enum BulkSizer {
    /// What `measure` found. When cancelled part-way, `complete` is false and the numbers are a floor.
    struct Measurement: Sendable, Equatable {
        var bytes: Int64 = 0
        /// Regular files (a hard-linked file counts once).
        var files: Int = 0
        /// Folders below the starting one.
        var folders: Int = 0
        var complete: Bool = true
        /// Private places inside, not opened and not in the numbers.
        var privatePlaces: Int = 0
        /// Other places not opened (macOS wouldn't, another disk, the cloud), not in the numbers.
        var notLooked: Int = 0

        /// Why the whole isn't binned, from what was seen inside (and what couldn't be).
        var hold: HoldReason? { privatePlaces > 0 ? .holdsPrivate : notLooked > 0 ? .cantTell : nil }
    }

    /// Bytes on disk under `path` (or of `path`, if it's a file). Hard-linked files count once.
    /// Nil if cancelled part-way.
    static func allocatedSize(atPath path: String, policy: PathPolicy, threads: Int = 4, cancel: CancellationFlag) -> Int64? {
        let m = measure(atPath: path, policy: policy, threads: threads, cancel: cancel)
        return m.complete ? m.bytes : nil
    }

    /// Bytes, files and folders under `path`. A file is one file of its own size; a link or anything
    /// else is nothing. Something missing measures as an empty, complete nothing. Outside home, only
    /// an app being uninstalled (`isApp`) is measured.
    static func measure(atPath path: String, policy: PathPolicy, threads: Int = 4, cancel: CancellationFlag, isApp: Bool = false) -> Measurement {
        var st = stat()
        guard lstat(path, &st) == 0 else { return Measurement() }
        switch st.st_mode & S_IFMT {
        case S_IFREG:
            let real = PathPolicy.realPath(path) ?? path
            if !isApp, !policy.mayListResolved(real) { return Measurement(privatePlaces: 1) }
            if st.st_flags & UInt32(SF_DATALESS) != 0 { return Measurement(files: 1) }
            return Measurement(bytes: Int64(st.st_blocks) * 512, files: 1)
        case S_IFDIR: break
        default: return Measurement()
        }
        let p = DiskSurvey(policy: policy, root: URL(fileURLWithPath: path), options: .sizeOnly(for: policy, threads: threads, isApp: isApp))
            .runToEnd(cancel: cancel)
        return Measurement(bytes: p.bytes, files: p.files, folders: p.folders, complete: p.state == .finished && !cancel.isCancelled,
                           privatePlaces: p.privatePlaces, notLooked: p.notLookedTotal)
    }

    /// Whether anything private is inside, stopping at the first, or could be somewhere that couldn't
    /// be looked in. A folder like that is never binned: not knowing counts against it.
    static func hold(inside path: String, policy: PathPolicy) -> HoldReason? {
        var st = stat()
        guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { return nil }
        var options = SurveyOptions.sizeOnly(for: policy, threads: 4)
        options.stopsAtPrivate = true
        let p = DiskSurvey(policy: policy, root: URL(fileURLWithPath: path), options: options).runToEnd()
        if p.privatePlaces > 0 { return .holdsPrivate }
        return p.state == .finished && p.notLookedTotal == 0 ? nil : .cantTell
    }
}

/// Sizes for things that didn't come from a scan (a drop from Finder). Blocking: call off the main actor.
public enum ItemSize {
    /// Bytes on disk under a folder or of a file, links not followed. Nil if cancelled.
    public static func onDisk(_ url: URL, policy: PathPolicy, cancel: CancellationFlag = CancellationFlag()) -> Int64? {
        BulkSizer.allocatedSize(atPath: url.path, policy: policy, cancel: cancel)
    }

    /// The same, and why the whole isn't binned: something private is inside (which is never
    /// counted), or part of it couldn't be looked in.
    public static func look(_ url: URL, policy: PathPolicy, isApp: Bool = false) -> (bytes: Int64, hold: HoldReason?) {
        let m = BulkSizer.measure(atPath: url.path, policy: policy, cancel: CancellationFlag(), isApp: isApp)
        return (m.bytes, m.hold)
    }
}
