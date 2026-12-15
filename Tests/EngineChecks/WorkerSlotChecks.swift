import Foundation
#if canImport(Android)
import Android
#endif

/// The slots that keep runs of the checks at once from taking more than half the machine (WorkerSlots.swift). Each
/// check has a pool of its own, in a folder with a UUID in its name, away from the machine's.
struct WorkerSlotChecks {
    func pool(size: Int) -> SlotPool {
        SlotPool(folder: FileManager.default.temporaryDirectory.appendingPathComponent("slots-\(UUID().uuidString)").path,
                 size: size)
    }

    func held(_ t: SlotPool.Taken) -> Slot? {
        if case let .slot(s) = t { return s }
        return nil
    }

    func allHeld(_ t: SlotPool.Taken) -> Bool {
        if case .allHeld = t { return true }
        return false
    }

    /// Slots are taken until none is left, and one let go of is taken again.
    func takenAndReleased() {
        let pool = pool(size: 2)
        defer { try? FileManager.default.removeItem(atPath: pool.folder) }
        let a = held(pool.take()), b = held(pool.take())
        expect(a != nil && b != nil, "two slots of two")
        expect(allHeld(pool.take()), "a third while both are held")
        a?.release()
        let c = held(pool.take())
        expect(c != nil, "the one let go of, taken again")
        expect(allHeld(pool.take()), "full again")
        b?.release()
        c?.release()
        let d = held(pool.take()), e = held(pool.take())
        expect(d != nil && e != nil, "both free again")
        d?.release()
        e?.release()
    }

    /// A slot held by a process that's killed, with no chance to let go of it, is free as soon as it's gone.
    func freedWhenItsProcessIsKilled() {
        let pool = pool(size: 1)
        defer { try? FileManager.default.removeItem(atPath: pool.folder) }
        let p = Workers.copy([Workers.holdKey: pool.folder])
        let pipe = Pipe()
        p.standardOutput = pipe
        do { try p.run() } catch { expect(false, "couldn't start a copy: \(error)"); return }
        defer {
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            p.waitUntilExit()
        }
        var said = Data()
        while !said.contains(UInt8(ascii: "\n")) {
            let more = pipe.fileHandleForReading.availableData
            if more.isEmpty { break }
            said += more
        }
        expect(String(decoding: said, as: UTF8.self) == "held\n", "the copy said \(String(decoding: said, as: UTF8.self))")
        expect(allHeld(pool.take()), "held by the copy")
        kill(p.processIdentifier, SIGKILL)
        p.waitUntilExit()
        expect(p.terminationReason == .uncaughtSignal, "the copy was killed")
        let s = held(pool.take())
        expect(s != nil, "free once the copy is gone")
        s?.release()
    }

    /// A folder that can't be used means no pool, so a run starts its workers as it did before slots.
    func noPoolWhereTheFolderCantBeMade() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("slots-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: file.path, contents: Data())
        defer { try? FileManager.default.removeItem(at: file) }
        guard case .noPool = SlotPool(folder: file.path, size: 2).take() else { return expect(false, "a pool in a file") }
    }
}

extension WorkerSlotChecks: CheckList {
    static var checks: [Check] {
        [
            ("takenAndReleased", { WorkerSlotChecks().takenAndReleased() }),
            ("freedWhenItsProcessIsKilled", { WorkerSlotChecks().freedWhenItsProcessIsKilled() }),
            ("noPoolWhereTheFolderCantBeMade", { WorkerSlotChecks().noPoolWhereTheFolderCantBeMade() }),
        ]
    }
}
