import Foundation

// The C functions the phone app calls through JNI, over `MobileBridge`. Text is UTF-8 and NUL-terminated. Every
// string returned is the caller's to give back with `financy_free`, and bytes with `financy_free_bytes`.

@_cdecl("financy_version")
public func financy_version() -> UnsafeMutablePointer<CChar>? {
    strdup(MobileBridge.version())
}

/// Opens a data file's bytes; the answer's `result.session` names it in the other calls.
@_cdecl("financy_open")
public func financy_open(_ bytes: UnsafePointer<UInt8>?, _ length: Int64, _ today: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    let data = bytes.map { Data(bytes: $0, count: Int(max(length, 0))) } ?? Data()
    return strdup(MobileBridge.open(data, today: today.map { String(cString: $0) } ?? ""))
}

@_cdecl("financy_demo")
public func financy_demo(_ today: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    strdup(MobileBridge.demo(today: today.map { String(cString: $0) } ?? ""))
}

@_cdecl("financy_call")
public func financy_call(_ session: Int64, _ request: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    strdup(MobileBridge.call(Int(session), request.map { String(cString: $0) } ?? ""))
}

/// The bytes to save, with their count in `length`; NULL for a session that isn't open.
@_cdecl("financy_bytes_to_save")
public func financy_bytes_to_save(_ session: Int64, _ length: UnsafeMutablePointer<Int64>?) -> UnsafeMutablePointer<UInt8>? {
    length?.pointee = 0
    guard let data = MobileBridge.bytesToSave(Int(session)), let out = malloc(max(data.count, 1)) else { return nil }
    let bytes = out.bindMemory(to: UInt8.self, capacity: max(data.count, 1))
    data.copyBytes(to: bytes, count: data.count)
    length?.pointee = Int64(data.count)
    return bytes
}

@_cdecl("financy_close")
public func financy_close(_ session: Int64) {
    MobileBridge.close(Int(session))
}

@_cdecl("financy_free")
public func financy_free(_ text: UnsafeMutablePointer<CChar>?) {
    free(text)
}

@_cdecl("financy_free_bytes")
public func financy_free_bytes(_ bytes: UnsafeMutablePointer<UInt8>?) {
    free(bytes)
}
