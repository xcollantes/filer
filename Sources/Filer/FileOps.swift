import AppKit
import Synchronization
import SwiftUI

/// One reversible change on disk.
nonisolated enum Change: Sendable, Equatable {
    case moved(from: URL, to: URL)
    case created(URL)
    case trashed(from: URL, to: URL)
    /// A file rewritten in place; `backup` holds the other version.
    case swapped(URL, backup: URL)

    /// Where the item is now, if it is still in sight.
    var location: URL? {
        switch self {
        case .moved(_, let to): to
        case .created(let url): url
        case .trashed: nil
        case .swapped(let url, _): url
        }
    }
}

nonisolated enum Resolution { case replace, keepBoth, skip }

/// Synchronous file primitives; every one returns its `Change`.
nonisolated enum FileOps {
    static let putBackKey = "local.filer.putback"

    static func split(_ name: String) -> (base: String, ext: String) {
        let ext = (name as NSString).pathExtension
        var base = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        // "a 2" → "a" so the next copy is "a 3", not "a 2 2".
        if let r = base.range(of: #" \d+$"#, options: .regularExpression) {
            base.removeSubrange(r)
        }
        return (base, ext)
    }

    /// One free "base N.ext" number shared by every member of a set.
    static func uniqueNames(_ names: [String], taken: Set<String>)
        -> [String]
    {
        let lower = Set(taken.map { $0.lowercased() })
        if !names.contains(where: { lower.contains($0.lowercased()) }) {
            return names
        }
        for n in 2... {
            let candidate = names.map { name -> String in
                let (base, ext) = split(name)
                return ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            }
            if !candidate.contains(where: { lower.contains($0.lowercased()) })
            {
                return candidate
            }
        }
        fatalError("unreachable")
    }

    /// Settles name conflicts before anything moves. `nil` = skip.
    static func planNames(
        _ groups: [[String]], taken: Set<String>,
        resolve: (String) -> Resolution
    ) -> [(names: [String], replace: [String])?] {
        var taken = Set(taken.map { $0.lowercased() })
        return groups.map { names in
            let clash = names.filter { taken.contains($0.lowercased()) }
            var result = (names: names, replace: [String]())
            if !clash.isEmpty {
                switch resolve(names[0]) {
                case .skip: return nil
                case .replace: result.replace = clash
                case .keepBoth:
                    result.names = uniqueNames(names, taken: taken)
                }
            }
            taken.formUnion(result.names.map { $0.lowercased() })
            return result
        }
    }

    /// Same-volume move/rename that never overwrites.
    @discardableResult
    static func move(_ src: URL, to dst: URL) throws -> Change {
        let caseOnly = src.path.lowercased() == dst.path.lowercased()
        let flags = caseOnly ? 0 : UInt32(RENAME_EXCL)
        if renamex_np(src.path, dst.path, flags) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return .moved(from: src, to: dst)
    }

    /// Moves to the Trash and records the original path for Put Back.
    static func trash(_ url: URL) throws -> Change {
        var out: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &out)
        guard let trashed = out as URL? else {
            throw CocoaError(.fileWriteUnknown)
        }
        let path = Array(url.path.utf8)
        _ = setxattr(trashed.path, putBackKey, path, path.count, 0, 0)
        return .trashed(from: url, to: trashed)
    }

    static func putBackPath(_ trashed: URL) -> String? {
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = getxattr(trashed.path, putBackKey, &buf, buf.count, 0, 0)
        return n > 0 ? String(decoding: buf[..<n], as: UTF8.self) : nil
    }

    static func newFolder(in dir: URL) throws -> URL {
        let taken = Set((try? FileManager.default
            .contentsOfDirectory(atPath: dir.path)) ?? [])
        let name = uniqueNames(["untitled folder"], taken: taken)[0]
        let url = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: false)
        return url
    }

    /// Undoes `changes` (last first) and returns the inverse. Undoing a
    /// creation moves it to the Trash, so undo never deletes.
    static func revert(_ changes: [Change]) throws -> [Change] {
        try changes.reversed().map { change in
            switch change {
            case .moved(let from, let to), .trashed(let from, let to):
                do {
                    return try move(to, to: from)
                } catch let e as POSIXError where e.code == .EXDEV {
                    // ponytail: a cross-volume undo copies on the main
                    // thread; move it into a Job if big clips make it hurt.
                    try FileManager.default.moveItem(at: to, to: from)
                    return .moved(from: to, to: from)
                }
            case .created(let url):
                return try trash(url)
            case .swapped(let url, let backup):
                if renamex_np(url.path, backup.path, UInt32(RENAME_SWAP))
                    != 0
                {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                return change
            }
        }
    }
}

/// Bytes copied so far; written by `copyfile`'s callback thread, read by
/// the HUD 10×/s.
nonisolated final class CopyProgress: Sendable {
    private struct State {
        var done: Int64 = 0, base: Int64 = 0, current: Int64 = 0
        var cancelled = false
    }

    private let state = Mutex(State())

    var done: Int64 { state.withLock { $0.done } }
    var isCancelled: Bool { state.withLock { $0.cancelled } }
    func cancel() { state.withLock { $0.cancelled = true } }

    fileprivate func begin() {
        state.withLock { $0.base = $0.done; $0.current = 0 }
    }

    func setCurrent(_ bytes: Int64) {
        state.withLock {
            $0.current = bytes
            $0.done = max($0.done, $0.base + bytes)
        }
    }

    fileprivate func finishFile(_ size: Int64) {
        state.withLock {
            $0.base += max(size, $0.current)
            $0.current = 0
            $0.done = max($0.done, $0.base)
        }
    }

    fileprivate func end(at total: Int64) {
        state.withLock {
            $0.done = max($0.done, total)
            $0.base = $0.done
        }
    }
}

/// `copyfile(3)`: recursive, cloning on APFS, never overwriting.
nonisolated enum CopyEngine {
    static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
        guard let v = try? url.resourceValues(forKeys: keys) else { return 0 }
        if v.isDirectory != true { return Int64(v.fileSize ?? 0) }
        var total: Int64 = 0
        let en = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(keys))
        while let child = en?.nextObject() as? URL {
            total += Int64((try? child.resourceValues(forKeys: keys))?
                .fileSize ?? 0)
        }
        return total
    }

    static func copy(_ src: URL, to dst: URL, progress: CopyProgress,
                     clone: Bool = true) async throws
    {
        try await withCheckedThrowingContinuation {
            (cont: CheckedContinuation<Void, any Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(with: Result {
                    try copySync(src, dst, progress, clone)
                })
            }
        }
    }

    private static func copySync(_ src: URL, _ dst: URL,
                                 _ progress: CopyProgress, _ clone: Bool)
        throws
    {
        if FileManager.default.fileExists(atPath: dst.path) {
            throw POSIXError(.EEXIST)
        }
        let start = progress.done
        progress.begin()
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        let callback: copyfile_callback_t = { what, stage, st, src, _, ctx in
            let p = Unmanaged<CopyProgress>.fromOpaque(ctx!)
                .takeUnretainedValue()
            if p.isCancelled { return COPYFILE_QUIT }
            if what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS {
                var copied: off_t = 0
                copyfile_state_get(st, UInt32(COPYFILE_STATE_COPIED), &copied)
                p.setCurrent(Int64(copied))
            } else if what == COPYFILE_RECURSE_FILE,
                      stage == COPYFILE_FINISH, let src
            {
                var s = stat()
                stat(src, &s)
                p.finishFile(Int64(s.st_size))
            }
            return COPYFILE_CONTINUE
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB),
                           unsafeBitCast(callback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX),
                           Unmanaged.passUnretained(progress).toOpaque())
        var flags = COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_EXCL
            | COPYFILE_NOFOLLOW_SRC
        if clone { flags |= COPYFILE_CLONE }
        if copyfile(src.path, dst.path, state, copyfile_flags_t(flags)) != 0
        {
            let code = errno
            // Only this job's own partial item is removed.
            try? FileManager.default.removeItem(at: dst)
            if progress.isCancelled || code == ECANCELED {
                throw CancellationError()
            }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        progress.end(at: start + size(of: src))
    }
}

/// A running copy/move shown in the toolbar HUD.
final class Job: Identifiable {
    let id = UUID()
    let title: String
    let total: Int64
    let progress = CopyProgress()

    init(title: String, total: Int64) {
        self.title = title
        self.total = total
    }
}

@Observable final class Jobs {
    static let shared = Jobs()
    var running: [Job] = []
}

/// The app-wide undo stack (Finder-style: one for every window).
enum Undo {
    static let manager = UndoManager()

    static func record(_ changes: [Change], name: String) {
        guard !changes.isEmpty else { return }
        manager.registerUndo(withTarget: manager) { _ in
            MainActor.assumeIsolated {
                do {
                    let inverse = try FileOps.revert(changes)
                    record(inverse, name: name)
                    changed(inverse.compactMap(\.location))
                } catch {
                    changed([])
                    NSAlert(error: error).runModal()
                }
            }
        }
        manager.setActionName(name)
    }

    /// Tells every open folder to refresh and select `urls`.
    static func changed(_ urls: [URL]) {
        NotificationCenter.default.post(name: .filesChanged, object: urls)
    }
}

/// Copy or move groups of URLs (sets travel together) into a folder.
enum Transfer {
    static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        let k: Set<URLResourceKey> = [.volumeIdentifierKey]
        guard let x = try? a.resourceValues(forKeys: k).volumeIdentifier,
              let y = try? b.resourceValues(forKeys: k).volumeIdentifier
        else { return false }
        return x.isEqual(y)
    }

    /// Returns the destination URLs. Conflicts are settled first.
    @discardableResult
    static func run(_ groups: [[URL]], to dir: URL, move: Bool) async
        -> [URL]
    {
        let groups = groups.filter { g in
            let parent = g[0].deletingLastPathComponent()
            let intoSelf = g.contains {
                dir.standardizedFileURL.path.hasPrefix(
                    $0.standardizedFileURL.path + "/")
                    || dir.standardizedFileURL == $0.standardizedFileURL
            }
            return !intoSelf && !(move && parent.path == dir.path)
        }
        guard !groups.isEmpty else { return [] }
        let taken = Set((try? FileManager.default
            .contentsOfDirectory(atPath: dir.path)) ?? [])
        let duplicate = !move && groups.allSatisfy {
            $0[0].deletingLastPathComponent().path == dir.path
        }
        var applyAll: Resolution?
        let plan = FileOps.planNames(
            groups.map { $0.map(\.lastPathComponent) }, taken: taken
        ) { name in
            if duplicate { return .keepBoth }
            if let applyAll { return applyAll }
            let (r, all) = askConflict(name, in: dir)
            if all { applyAll = r }
            return r
        }
        var changes: [Change] = []
        var copies: [(URL, URL)] = []
        var errors: [any Error] = []
        for (group, p) in zip(groups, plan) {
            guard let p else { continue }
            for name in p.replace {
                do {
                    changes.append(try FileOps.trash(
                        dir.appendingPathComponent(name)))
                } catch { errors.append(error) }
            }
            for (src, name) in zip(group, p.names) {
                let dst = dir.appendingPathComponent(name)
                if move, sameVolume(src, dir) {
                    do { changes.append(try FileOps.move(src, to: dst)) }
                    catch { errors.append(error) }
                } else {
                    copies.append((src, dst))
                }
            }
        }
        if !copies.isEmpty {
            changes += await copyAll(copies, move: move, errors: &errors)
        }
        Undo.record(changes, name: move ? "Move" : "Copy")
        let dests = changes.compactMap(\.location)
            .filter { $0.deletingLastPathComponent().path == dir.path }
        Undo.changed(dests)
        if let e = errors.first(where: { !($0 is CancellationError) }) {
            NSAlert(error: e).runModal()
        }
        return dests
    }

    private static func copyAll(_ pairs: [(URL, URL)], move: Bool,
                                errors: inout [any Error]) async -> [Change]
    {
        let total = pairs.reduce(0) { $0 + CopyEngine.size(of: $1.0) }
        let verb = move ? "Moving" : "Copying"
        let job = Job(title: "\(verb) \(pairs.count) item"
            + (pairs.count == 1 ? "" : "s"), total: total)
        Jobs.shared.running.append(job)
        defer { Jobs.shared.running.removeAll { $0 === job } }
        var changes: [Change] = []
        for (src, dst) in pairs {
            do {
                try await CopyEngine.copy(src, to: dst, progress: job.progress)
                if move {
                    // Cross-volume: delete the source only after a
                    // verified copy.
                    guard CopyEngine.size(of: src) == CopyEngine.size(of: dst)
                    else { throw CocoaError(.fileWriteUnknown) }
                    try FileManager.default.removeItem(at: src)
                    changes.append(.moved(from: src, to: dst))
                } else {
                    changes.append(.created(dst))
                }
            } catch {
                errors.append(error)
                if error is CancellationError { break }
            }
        }
        return changes
    }

    private static func askConflict(_ name: String, in dir: URL)
        -> (Resolution, Bool)
    {
        let alert = NSAlert()
        alert.messageText = "“\(name)” already exists in “"
            + "\(dir.lastPathComponent)”."
        alert.informativeText = "Replace moves the existing item to the "
            + "Trash. Keep Both adds a number to the new item."
        alert.addButton(withTitle: "Keep Both")
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Skip")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Apply to all"
        let r: Resolution = switch alert.runModal() {
        case .alertFirstButtonReturn: .keepBoth
        case .alertSecondButtonReturn: .replace
        default: .skip
        }
        return (r, alert.suppressionButton?.state == .on)
    }
}

/// Toolbar HUD: running jobs with progress and a cancel button.
struct JobsHUD: View {
    let jobs = Jobs.shared

    var body: some View {
        if let job = jobs.running.last {
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                HStack(spacing: 6) {
                    ProgressView(value: Double(job.progress.done),
                                 total: Double(max(job.total, 1)))
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                    Text(job.title + (jobs.running.count > 1
                        ? " (+\(jobs.running.count - 1))" : ""))
                        .font(.caption).lineLimit(1)
                    Button { job.progress.cancel() } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain).focusable(false)
                    .help("Cancel")
                }
                .padding(.horizontal, 6)
            }
        }
    }
}
