import Foundation
import zlib

enum BoundedGzip {
    /// Some public sitemaps are gzip files without a Content-Encoding header.
    static func decoded(_ data: Data, maximumBytes: Int = 2_500_000) throws -> Data {
        guard data.starts(with: [0x1f, 0x8b]) else {
            guard data.count <= maximumBytes else { throw PhotoSourceError.imageTooLarge }
            return data
        }
        var stream = z_stream()
        guard inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw PhotoSourceError.invalidResponse
        }
        defer { inflateEnd(&stream) }
        return try data.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: input.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(data.count)
            var result = Data()
            var buffer = [UInt8](repeating: 0, count: 32_768)
            var status = Z_OK
            repeat {
                try Task.checkCancellation()
                let count = buffer.count
                status = buffer.withUnsafeMutableBufferPointer { output in
                    stream.next_out = output.baseAddress
                    stream.avail_out = uInt(count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                guard status == Z_OK || status == Z_STREAM_END else { throw PhotoSourceError.invalidResponse }
                let written = count - Int(stream.avail_out)
                guard result.count + written <= maximumBytes else { throw PhotoSourceError.imageTooLarge }
                result.append(contentsOf: buffer.prefix(written))
                guard written > 0 || status == Z_STREAM_END else { throw PhotoSourceError.invalidResponse }
            } while status != Z_STREAM_END
            return result
        }
    }
}
