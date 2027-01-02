import CryptoKit
import Foundation

struct RynlinkOutgoing: Equatable {
    let url: URL
    let name: String
    let size: Int64
    let modified: Date?

    /// nil for folders and things that can't be read.
    init?(_ url: URL) {
        let real = url.resolvingSymlinksInPath()
        guard let v = try? real.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              v.isRegularFile == true, let size = v.fileSize else { return nil }
        self.url = real
        name = url.lastPathComponent
        self.size = Int64(size)
        modified = v.contentModificationDate
    }

    var unchanged: Bool {
        guard let v = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return false }
        return v.fileSize.map(Int64.init) == size && v.contentModificationDate == modified
    }
}

/// Pairing, sending and receiving over an open channel (docs/rynlink.md, sections 6 and 7).
enum RynlinkProtocol {
    // MARK: - Pairing

    /// Returns once both users have said that the codes match. `ask` shows the code.
    static func pair(_ ch: RynlinkChannel, initiator: Bool, ask: @escaping (String) async -> Bool) async throws {
        let mine = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
        let theirs: Data
        func nonce() async throws -> Data {
            guard let n = Data(hex: try await ch.expect("pairNonce").value ?? "", count: 32) else { throw RynlinkError.broken("nonce") }
            return n
        }
        if initiator {
            try await ch.send(.init(type: "pairCommit", value: RynlinkCode.commit(hash: ch.handshakeHash, nonce: mine).hex))
            theirs = try await nonce()
            try await ch.send(.init(type: "pairNonce", value: mine.hex))
        } else {
            guard let commit = Data(hex: try await ch.expect("pairCommit").value ?? "", count: 32) else { throw RynlinkError.broken("commit") }
            try await ch.send(.init(type: "pairNonce", value: mine.hex))
            theirs = try await nonce()
            guard RynlinkCode.commit(hash: ch.handshakeHash, nonce: theirs) == commit else { throw RynlinkError.broken("commit does not match") }
        }
        let code = RynlinkCode.code(hash: ch.handshakeHash, initiator: initiator ? mine : theirs, responder: initiator ? theirs : mine)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { _ = try await ch.expect("pairConfirm") }
            group.addTask {
                guard await ask(code) else {
                    try? await ch.send(.init(type: "pairCancel"))
                    throw RynlinkError.pairingStopped
                }
                try await ch.send(.init(type: "pairConfirm"))
            }
            do { for _ in 0..<2 { try await group.next() } } catch { ch.close(); group.cancelAll(); throw error }
        }
        if initiator { try? await ch.send(.init(type: "bye")) } else { _ = try? await ch.within(5) { try await ch.expect("bye") } }
        ch.close()
    }

    // MARK: - Sending

    /// Returns the places of the files the other side could not keep.
    static func send(_ ch: RynlinkChannel, id: String, files: [RynlinkOutgoing], accepted: @escaping () -> Void,
                     progress: @escaping (Int64) -> Void) async throws -> [Int] {
        try await ch.send(.init(type: "offer", id: id, files: files.map { .init(name: $0.name, size: $0.size) }))
        let answer = try await ch.within(140) { try await ch.expect("answer") }
        guard answer.id == id, let ok = answer.accept else { throw RynlinkError.broken("answer") }
        guard ok else { throw RynlinkError.declined(answer.reason ?? "declined") }
        var offsets = [Int64](repeating: 0, count: files.count)
        for h in answer.have ?? [] {
            guard files.indices.contains(h.file), (0...files[h.file].size).contains(h.offset) else { throw RynlinkError.broken("have") }
            offsets[h.file] = h.offset
        }
        accepted()
        let start = offsets
        return try await withThrowingTaskGroup(of: [Int].self) { group in
            group.addTask {
                var bad: [Int] = []
                for i in files.indices {
                    let r = try await ch.expect("fileResult")
                    guard r.file == i, let ok = r.ok else { throw RynlinkError.broken("fileResult") }
                    if !ok { bad.append(i) }
                }
                return bad
            }
            group.addTask {
                var total: Int64 = 0
                for (i, f) in files.enumerated() {
                    do { try await sendFile(ch, i, f, from: start[i]) { progress(total + $0) } } catch RynlinkError.file(let why) {
                        try? await ch.send(.init(type: "cancel", id: id, reason: why))
                        throw RynlinkError.file(why)
                    } catch RynlinkError.lost {
                        // The other side may have said why before it closed: let that be read first.
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                        throw RynlinkError.lost
                    }
                    total += f.size
                }
                return []
            }
            var bad: [Int] = []
            do { while let r = try await group.next() { bad += r } } catch { ch.close(); throw error }
            try? await ch.send(.init(type: "bye"))
            ch.close()
            return bad
        }
    }

    private static func sendFile(_ ch: RynlinkChannel, _ i: Int, _ f: RynlinkOutgoing, from offset: Int64, progress: (Int64) -> Void) async throws {
        guard f.unchanged else { throw RynlinkError.file("changed") }
        guard let h = try? FileHandle(forReadingFrom: f.url) else { throw RynlinkError.file("read") }
        defer { try? h.close() }
        func read(_ most: Int64) throws -> Data {
            let d: Data?
            do { d = try h.read(upToCount: Int(min(most, Int64(RynlinkLimits.chunk)))) } catch { throw RynlinkError.file("read") }
            guard let d, !d.isEmpty else { throw RynlinkError.file("changed") }
            return d
        }
        try await ch.send(.init(type: "file", file: i, offset: offset))
        var hash = SHA256(), at: Int64 = 0
        while at < offset {   // the part that is there already counts for the sum, too
            let d = try autoreleasepool { try read(offset - at) }
            hash.update(data: d)
            at += Int64(d.count)
        }
        progress(at)
        while at < f.size {
            let d = try autoreleasepool { try read(f.size - at) }
            hash.update(data: d)
            try await ch.send(data: d)
            at += Int64(d.count)
            progress(at)
        }
        guard f.unchanged else { throw RynlinkError.file("changed") }
        try await ch.send(.init(type: "fileEnd", file: i, sha256: Data(hash.finalize()).hex))
    }

    // MARK: - Receiving

    enum Answer: Equatable { case accept, decline(String) }
    struct Received { var urls: [URL] = []; var failed = 0 }

    /// The offer, checked. What doesn't fit the limits ends the connection.
    static func offer(_ ch: RynlinkChannel) async throws -> (id: String, files: [RynlinkMessage.File]) {
        let m = try await ch.within(30) { try await ch.expect("offer") }
        guard let id = m.id, Data(hex: id, count: 16) != nil, let files = m.files, (1...RynlinkLimits.files).contains(files.count) else {
            throw RynlinkError.broken("offer")
        }
        var total: Int64 = 0
        for f in files {
            guard (0...RynlinkLimits.number).contains(f.size) else { throw RynlinkError.broken("size") }
            total += f.size   // 1000 * 2^53 fits
        }
        return (id, files)
    }

    static func receive(_ ch: RynlinkChannel, key: String, id: String, files: [RynlinkMessage.File], store: RynlinkStore, folder: URL,
                        ask: @escaping () async -> Answer, accepted: @escaping () -> Void,
                        progress: @escaping (Int64) -> Void) async throws -> Received {
        var receipt: RynlinkReceipt
        let old = store.receipt(key: key, id: id)
        let resumed = old.map { $0.files == files } ?? false
        receipt = resumed ? old! : RynlinkReceipt(key: key, id: id, files: files)
        if let old, !resumed { store.forget(old, deleteParts: true) }

        var have = [Int64](repeating: 0, count: files.count)
        for i in files.indices {
            if receipt.done[i] != nil { have[i] = files[i].size } else if let p = receipt.parts[i] {
                let size = (try? FileManager.default.attributesOfItem(atPath: p)[.size] as? NSNumber)?.int64Value
                if let size, size <= files[i].size { have[i] = size } else {
                    try? FileManager.default.removeItem(atPath: p)
                    receipt.parts[i] = nil
                }
            }
        }
        let offsets = have
        let missing = zip(files, offsets).reduce(Int64(0)) { $0 + $1.0.size - $1.1 }

        // The sender may cancel or go away while the user decides, so reading goes on meanwhile.
        // After "accept" that same read brings the first message of the first file.
        let first = try await withThrowingTaskGroup(of: RynlinkChannel.Event?.self) { group in
            group.addTask { try await ch.next() }
            group.addTask {
                var answer: Answer = resumed ? .accept : await ask()
                if answer == .accept, room(folder) < missing { answer = .decline("no-space") }
                if case .decline(let why) = answer {
                    try? await ch.send(.init(type: "answer", id: id, accept: false, reason: why))
                    throw RynlinkError.declined(why)
                }
                accepted()
                let list = offsets.enumerated().filter { $0.element > 0 }.map { RynlinkMessage.Have(file: $0.offset, offset: $0.element) }
                try await ch.send(.init(type: "answer", id: id, accept: true, have: list.isEmpty ? nil : list))
                return nil
            }
            var event: RynlinkChannel.Event?, answered = false
            do {
                while let r = try await group.next() {
                    if let r {
                        event = r
                        // Nothing but "cancel" may come before the answer.
                        if !answered { try check(r) }
                    } else { answered = true }
                }
            } catch {
                if case .broken? = error as? RynlinkError { await ch.fail("protocol") }
                ch.close(); group.cancelAll(); throw error
            }
            return event
        }
        func check(_ e: RynlinkChannel.Event) throws {
            if case .message(let m) = e, m.type == "cancel" { throw RynlinkError.cancelled(m.reason ?? "user") }
            if case .message(let m) = e, m.type == "file" { return }   // the answer was on its way already
            throw RynlinkError.broken("before the answer")
        }

        store.keep(receipt)
        var pending = first
        func next() async throws -> RynlinkChannel.Event {
            if let p = pending { pending = nil; return p }
            return try await ch.next()
        }
        func message(_ type: String) async throws -> RynlinkMessage {
            guard case .message(let m) = try await next() else { throw RynlinkError.broken("data instead of \(type)") }
            if m.type == "cancel" { throw RynlinkError.cancelled(m.reason ?? "user") }
            if m.type == "bye" { throw RynlinkError.lost }
            guard m.type == type else { throw RynlinkError.broken("\(m.type) instead of \(type)") }
            return m
        }

        var out = Received(), before: Int64 = 0
        do {
            for (i, f) in files.enumerated() {
                let start = try await message("file")
                guard start.file == i, start.offset == offsets[i] else { throw RynlinkError.broken("file") }
                if let done = receipt.done[i] {
                    let end = try await message("fileEnd")
                    guard end.file == i else { throw RynlinkError.broken("fileEnd") }
                    let same = end.sha256 == done.sha256
                    try await ch.send(.init(type: "fileResult", reason: same ? nil : "hash", file: i, ok: same))
                    if same { out.urls.append(URL(fileURLWithPath: done.path)) } else { out.failed += 1 }
                    before += f.size
                    progress(before)
                    continue
                }
                let part: URL
                if let p = receipt.parts[i] { part = URL(fileURLWithPath: p) } else {
                    part = RynlinkName.free(RynlinkName.clean(f.name), in: folder).appendingPathExtension(String(RynlinkLimits.partSuffix.dropFirst()))
                    do { try Data().write(to: part, options: .withoutOverwriting) } catch { throw RynlinkError.file("write") }
                    receipt.parts[i] = part.path
                    receipt.date = Date()
                    store.keep(receipt)
                }
                guard let h = try? FileHandle(forUpdating: part) else { throw RynlinkError.file("write") }
                defer { try? h.close() }
                var hash = SHA256(), at: Int64 = 0
                while at < offsets[i] {
                    guard let d = try? autoreleasepool(invoking: { try h.read(upToCount: Int(min(offsets[i] - at, 1 << 20))) }), !d.isEmpty else { throw RynlinkError.file("write") }
                    hash.update(data: d)
                    at += Int64(d.count)
                }
                progress(before + at)
                while at < f.size {
                    switch try await next() {
                    case .data(let d):
                        guard at + Int64(d.count) <= f.size else { throw RynlinkError.broken("more than announced") }
                        do { try h.write(contentsOf: d) } catch {
                            throw RynlinkError.file((error as NSError).code == NSFileWriteOutOfSpaceError || room(folder) < 1 << 20 ? "no-space" : "write")
                        }
                        hash.update(data: d)
                        at += Int64(d.count)
                        progress(before + at)
                    case .message(let m):
                        if m.type == "cancel" { throw RynlinkError.cancelled(m.reason ?? "user") }
                        if m.type == "bye" { throw RynlinkError.lost }
                        throw RynlinkError.broken("\(m.type) inside a file")
                    }
                }
                let end = try await message("fileEnd")
                guard end.file == i, let sum = end.sha256 else { throw RynlinkError.broken("fileEnd") }
                try? h.close()
                receipt.parts[i] = nil
                if sum == Data(hash.finalize()).hex {
                    let url = try finish(part, name: RynlinkName.clean(f.name), folder: folder)
                    receipt.done[i] = .init(path: url.path, sha256: sum)
                    store.keep(receipt)
                    out.urls.append(url)
                    try await ch.send(.init(type: "fileResult", file: i, ok: true))
                } else {
                    try? FileManager.default.removeItem(at: part)
                    out.failed += 1
                    store.keep(receipt)
                    try await ch.send(.init(type: "fileResult", reason: "hash", file: i, ok: false))
                }
                before += f.size
            }
        } catch {
            switch error as? RynlinkError {
            case .lost?: store.keep(receipt)   // can go on
            case .cancelled(let why)? where why != "user" && why != "changed": store.keep(receipt)
            case .file(let why)?:
                try? await ch.send(.init(type: "cancel", id: id, reason: why))
                store.forget(receipt, deleteParts: true)
            case .broken?:
                store.forget(receipt, deleteParts: true)
                await ch.fail("protocol")
            default: store.forget(receipt, deleteParts: true)
            }
            ch.close()
            throw error
        }
        store.forget(receipt, deleteParts: false)
        _ = try? await ch.within(5) { try await ch.expect("bye") }
        ch.close()
        return out
    }

    /// Give the finished file its name, marked as coming from another computer.
    private static func finish(_ part: URL, name: String, folder: URL) throws -> URL {
        var marked = part, v = URLResourceValues()
        v.quarantineProperties = [kLSQuarantineAgentNameKey as String: "Rynamic",
                                  kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String]
        do { try marked.setResourceValues(v) } catch { throw RynlinkError.file("write") }
        // The name the unfinished file was made for is its own, unless somebody took it meanwhile.
        var to = part.deletingPathExtension()
        for _ in 0..<50 {
            if renamex_np(part.path, to.path, UInt32(RENAME_EXCL)) == 0 { return to }
            guard errno == EEXIST else { break }
            to = RynlinkName.free(name, in: folder)
        }
        throw RynlinkError.file("write")
    }

    private static func room(_ folder: URL) -> Int64 {
        let v = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // The first is 0 on volumes that don't know it.
        return max(v?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(v?.volumeAvailableCapacity ?? 0))
    }
}
