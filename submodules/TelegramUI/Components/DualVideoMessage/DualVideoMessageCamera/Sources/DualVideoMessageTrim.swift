import Foundation

/// The trim of a recording in the preview, as the recording screen keeps it: the part kept, the file that part is cut
/// out into, and how often its cut failed; and what Send or "continue recording" takes from them
/// (`DualVideoMessageTrimmedTake`: a part cut away never goes), the action waiting for the cut, what a cut's end means
/// (kept, or its file no longer wanted) and which files are dropped when the preview is left. The files themselves
/// (their removal), the cut and the screen's phase stay with the screen: the operations here hand back what to remove
/// and what to run.
public struct DualVideoMessageTrim<File> {
    /// Names one cut as it begins: a cut's end is taken only for the cut still wanted (another cut of the same range
    /// may have begun since: a handle let go at a limit).
    public struct CutToken: Equatable {
        fileprivate let id: Int
    }

    /// What a cut's end means.
    public enum CutCompletion {
        /// Not wanted (the screen has left its preview, another part is kept, another cut began): the file is removed.
        case refused
        /// Kept. `run` is the action that waited for the cut, to run now (nil: none waited, or a handle is held: the
        /// action stays, and runs once it is let go).
        case accepted(run: (() -> Void)?)
    }

    /// What a take is for: what the screen says when the part kept can't be cut out differs.
    public enum Purpose: Equatable {
        case send
        case continueRecording
    }

    /// Said when the part kept could not be cut out, again.
    public enum Notice: Equatable {
        /// Send: nothing was sent.
        case nothingSent
        /// "Continue recording": the recording did not go on.
        case notContinued
    }

    public enum Take {
        /// Not trimmed: the whole recording.
        case whole
        /// The part kept, cut out.
        case trimmed(File)
        /// Cut out the part kept (again, after a failure: the failed cut is forgotten), and take once that is done.
        case cutFirst(ClosedRange<Double>)
        /// Its cut failed again: nothing goes, and the screen says `Notice`.
        case failed(Notice)
    }

    /// The part kept, in seconds into the recording; nil: the whole.
    public private(set) var range: ClosedRange<Double>?
    /// That part's cut: its range, its file (nil while under way, or when it failed), whether it is done.
    public private(set) var cut: (range: ClosedRange<Double>, file: File?, isDone: Bool)?
    /// Failed cuts of a part, since a failure was last said.
    private var failedCuts: (range: ClosedRange<Double>, count: Int)?
    /// The cut that is under way and wanted. (Only `finishCut` clears it: with the cut gone — back to the whole, a failed
    /// cut tried again, `reset` — the cut's range is what refuses a late end, and tokens are never reused, so a cut begun
    /// afterwards has a token of its own.)
    private var pendingToken: CutToken?
    private var lastTokenID = 0
    /// What was tapped while the part kept was still being cut out: runs once it is.
    private var waiting: (() -> Void)?

    public init() {
    }

    /// The handles were let go on `range` (nil: the whole). Back to the whole, the part cut out is not wanted: its file
    /// is handed back.
    public mutating func setRange(_ range: ClosedRange<Double>?) -> File? {
        self.range = range
        guard range == nil, let old = self.cut else {
            return nil
        }
        self.cut = nil
        return old.file
    }

    /// What Send waits for is settled: the whole is kept, or the part kept has been cut out (or failed to be).
    public var isSettled: Bool {
        guard let range = self.range else {
            return true
        }
        return self.cut?.range == range && self.cut?.isDone == true
    }

    /// A cut of `range` begins, unless it is the cut there already. Hands back its token (nil: it does not begin), and
    /// the file of the cut it replaces.
    public mutating func beginCut(_ range: ClosedRange<Double>) -> (token: CutToken?, replaced: File?) {
        guard self.cut?.range != range else {
            return (nil, nil)
        }
        let replaced = self.cut?.file
        self.cut = (range, nil, false)
        self.lastTokenID += 1
        let token = CutToken(id: self.lastTokenID)
        self.pendingToken = token
        return (token, replaced)
    }

    /// The cut `token` ended with `file` (nil: it failed). False when it is no longer the cut wanted (another began
    /// since, even of the same range; or the part is not kept any more): the caller removes the file.
    public mutating func finishCut(token: CutToken, file: File?) -> Bool {
        guard self.pendingToken == token, let range = self.cut?.range else {
            return false
        }
        self.pendingToken = nil
        self.cut = (range, file, true)
        if file == nil {
            let before = self.failedCuts?.range == range ? (self.failedCuts?.count ?? 0) : 0
            self.failedCuts = (range, before + 1)
        }
        return true
    }

    /// What `purpose` takes now.
    public mutating func take(for purpose: Purpose) -> Take {
        let failedCuts = self.failedCuts.flatMap { $0.range == self.range ? $0.count : nil } ?? 0
        let take = DualVideoMessageTrimmedTake.resolve(trimRange: self.range, cutRange: self.cut?.range, cutIsDone: self.cut?.isDone ?? false, cutSucceeded: self.cut?.file != nil, failedCuts: failedCuts)
        guard let range = self.range else {
            return .whole
        }
        switch take {
        case .whole:
            return .whole
        case .trimmed:
            if let file = self.cut?.file {
                return .trimmed(file)
            }
            return .cutFirst(range)
        case .cutFirst:
            return .cutFirst(range)
        case .retryCut:
            self.cut = nil
            return .cutFirst(range)
        case .failed:
            self.failedCuts = nil
            switch purpose {
            case .send:
                return .failed(.nothingSent)
            case .continueRecording:
                return .failed(.notContinued)
            }
        }
    }

    /// The recording goes on after the preview ("continue recording"): the trim is over, its failed cuts too (the next
    /// preview is of another recording, whose seconds may match). Hands back the cut's file.
    public mutating func reset() -> File? {
        let file = self.cut?.file
        self.range = nil
        self.cut = nil
        self.failedCuts = nil
        self.waiting = nil
        return file
    }

    // MARK: The action waiting for the cut

    /// Send or "continue recording" was tapped while the part kept was being cut out: `action` runs once it is (a later
    /// one replaces it).
    public mutating func wait(_ action: @escaping () -> Void) {
        self.waiting = action
    }

    /// The handles were let go: what waits goes now when the trim is settled already (the whole, or a part cut out
    /// before). Hands it back, and forgets it.
    public mutating func takeWaitingIfSettled() -> (() -> Void)? {
        guard self.waiting != nil, self.isSettled else {
            return nil
        }
        return self.takeWaiting()
    }

    /// The cut `token` of the screen ended. Not wanted (`refused`: the screen is no longer in its preview, or the cut
    /// is not the one wanted) or kept; kept, what waits runs unless a handle is held again (it runs once that is let go,
    /// for the part kept then).
    public mutating func completeCut(token: CutToken, file: File?, isInPreview: Bool, isHandleHeld: Bool) -> CutCompletion {
        guard isInPreview, self.finishCut(token: token, file: file) else {
            return .refused
        }
        guard !isHandleHeld else {
            return .accepted(run: nil)
        }
        return .accepted(run: self.takeWaiting())
    }

    private mutating func takeWaiting() -> (() -> Void)? {
        let action = self.waiting
        self.waiting = nil
        return action
    }
}

/// A file the trim's lists name (the recording, its cut).
public protocol DualVideoMessageTrimFile {
    var url: URL { get }
}

// MARK: The files dropped

extension DualVideoMessageTrim where File: DualVideoMessageTrimFile {
    /// "Continue recording" goes on from `base` (the whole recording, or the part cut out): the trim is over
    /// (`reset`), and what is no longer carried on is dropped: the whole recording `whole` and the cut, but `base`.
    public mutating func continueRecording(whole: File?, base: File) -> [URL] {
        let cut = self.reset()
        return [whole?.url, cut?.url].compactMap { $0 }.filter { $0 != base.url }
    }

    /// Delete from the preview: the recording and the part cut out of it.
    public func filesToDropOnDelete(whole: File?) -> [URL] {
        return [whole?.url, self.cut?.file?.url].compactMap { $0 }
    }

    /// Send took `take` (what `take(for: .send)` handed back): the file it does not send is dropped once the screen is
    /// gone (the preview plays the whole till then). Only a part cut out is sent in place of the whole; the whole
    /// recording, a cut still to be made and a failure send nothing of the trim's.
    public static func filesToDropOnSend(taking take: Take, whole: File) -> [URL] {
        switch take {
        case .trimmed:
            return [whole.url]
        case .whole, .cutFirst, .failed:
            return []
        }
    }
}

extension DualVideoMessageTrim.Take: Equatable where File: Equatable {
}
