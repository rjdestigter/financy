import Foundation
#if canImport(Android)
import Android
#endif

/// Worker slots shared by every run of the checks on this machine, so that several runs at once (from several
/// worktrees, say) share half the cores between them instead of each taking half.
///
/// A slot is a file in one folder, held with `flock`. The system lets go of the lock when the process holding it
/// ends, however it ends, so a run that crashes or is killed never keeps a slot: there's no pid to look up and
/// nothing to clean up.
struct SlotPool {
    let folder: String
    let size: Int

    /// The one for every run on this machine: as many slots as one run starts by itself, half the cores.
    static var machine: SlotPool {
        SlotPool(folder: FileManager.default.temporaryDirectory.appendingPathComponent("engine-checks-slots").path,
                 size: Workers.share)
    }

    enum Taken {
        case slot(Slot)
        /// Other processes hold every slot.
        case allHeld
        /// The folder can't be made or its files opened (another user's, on a shared /tmp): there's no pool to share.
        case noPool
    }

    /// A slot no process holds, held by this one from now on.
    func take() -> Taken {
        // Made once for everyone; any other process making it at the same moment is fine.
        mkdir(folder, 0o755)
        for i in 0..<size {
            let fd = open("\(folder)/slot-\(i)", O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
            guard fd >= 0 else { return .noPool }
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { return .slot(Slot(fd)) }
            close(fd)
        }
        return .allHeld
    }
}

/// A slot this process holds until `release()`, or until it ends.
final class Slot {
    private var fd: Int32
    init(_ fd: Int32) { self.fd = fd }
    /// Closing the only descriptor of the lock lets go of it.
    func release() {
        guard fd >= 0 else { return }
        close(fd)
        fd = -1
    }
    deinit { release() }
}
