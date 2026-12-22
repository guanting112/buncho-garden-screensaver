import Compression
import Foundation

/// Simple container: "BUNCHO1\0", UInt32 JSON length, JSON header, then LZFSE-compressed blobs.
struct PlateFile {
    struct Blob: Codable { var name: String, w: Int, h: Int, format: String, offset: Int, size: Int, raw: Int }
    struct Meta: Codable {
        var name = "", eye: [Float] = [], target: [Float] = [], fovY: Float = 20
        var sunDir: [Float] = [], sunE: [Float] = [], sunAngle: Float = 0
        var sh: [[Float]] = []  // 9 rgb radiance coefficients
        var goboX: [Float] = [], goboY: [Float] = [], goboOrg: [Float] = [], goboExt: Float = 1, goboRange: [Float] = [3, 5]
        var heightLo: [Float] = [], heightStep: Float = 0.002
        var zn: Float = 0.4
        var extra: [String: [Float]] = [:]
        var blobs: [Blob] = []
    }
    var meta = Meta()
    private(set) var data = Data()
    private var base = 0, payload = Data()

    init() {}
    mutating func add(_ name: String, _ w: Int, _ h: Int, _ format: String, _ raw: Data) {
        let c = PlateFile.lz(raw, .encode)
        meta.blobs.append(Blob(name: name, w: w, h: h, format: format, offset: payload.count, size: c.count, raw: raw.count))
        payload.append(c)
    }
    func write(_ path: String) throws {
        let j = try JSONEncoder().encode(meta)
        var d = "BUNCHO1\0".data(using: .ascii)!
        var n = UInt32(j.count)
        d.append(Data(bytes: &n, count: 4))
        d.append(j)
        d.append(payload)
        try d.write(to: URL(fileURLWithPath: path))
    }
    init(path: String) throws {
        data = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        guard data.count > 12, data.prefix(7) == "BUNCHO1".data(using: .ascii)! else {
            throw NSError(domain: "PlateFile", code: 1)
        }
        let n = Int(data.subdata(in: 8..<12).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        meta = try JSONDecoder().decode(Meta.self, from: data.subdata(in: 12..<12 + n))
        base = 12 + n
    }
    func blob(_ name: String) -> (Blob, Data)? {
        guard let b = meta.blobs.first(where: { $0.name == name }) else { return nil }
        return (b, PlateFile.lz(data.subdata(in: base + b.offset..<base + b.offset + b.size), .decode, raw: b.raw))
    }
    enum Op { case encode, decode }
    static func lz(_ d: Data, _ op: Op, raw: Int = 0) -> Data {
        if d.isEmpty { return d }
        let cap = op == .encode ? d.count + d.count / 8 + 4096 : raw
        var out = Data(count: cap)
        let n = out.withUnsafeMutableBytes { o in
            d.withUnsafeBytes { i in
                op == .encode
                    ? compression_encode_buffer(
                        o.bindMemory(to: UInt8.self).baseAddress!, cap, i.bindMemory(to: UInt8.self).baseAddress!, d.count, nil,
                        COMPRESSION_LZFSE)
                    : compression_decode_buffer(
                        o.bindMemory(to: UInt8.self).baseAddress!, cap, i.bindMemory(to: UInt8.self).baseAddress!, d.count, nil,
                        COMPRESSION_LZFSE)
            }
        }
        out.count = n
        return out
    }
}
