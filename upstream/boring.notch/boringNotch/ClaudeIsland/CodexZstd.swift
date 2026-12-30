//
//  CodexZstd.swift
//  boringNotch
//
//  kxisland: decompresses Codex rollout archives (.jsonl.zst). The decoder is
//  the official Zstandard single-file decompressor (BSD), see Zstd/LICENSE.
//

import Foundation

/// ZSTD_inBuffer and ZSTD_outBuffer.
private struct ZstdInput {
    var source: UnsafeRawPointer?
    var size: Int
    var position: Int
}

private struct ZstdOutput {
    var target: UnsafeMutableRawPointer?
    var size: Int
    var position: Int
}

@_silgen_name("ZSTD_createDStream")
private func ZSTD_createDStream() -> OpaquePointer?

@_silgen_name("ZSTD_freeDStream")
private func ZSTD_freeDStream(_ stream: OpaquePointer?) -> Int

@_silgen_name("ZSTD_decompressStream")
private func ZSTD_decompressStream(_ stream: OpaquePointer, _ output: UnsafeMutablePointer<ZstdOutput>,
                                   _ input: UnsafeMutablePointer<ZstdInput>) -> Int

@_silgen_name("ZSTD_isError")
private func ZSTD_isError(_ code: Int) -> UInt32

enum CodexZstd {
    private static let pieceSize = 1 << 20

    /// Unpacks one or more concatenated Zstandard frames and hands them over in
    /// pieces. False when the archive is damaged or cut off.
    static func decompress(_ packed: Data, each: (UnsafeRawBufferPointer) -> Void) -> Bool {
        guard !packed.isEmpty, let stream = ZSTD_createDStream() else { return false }
        defer { _ = ZSTD_freeDStream(stream) }
        let piece = UnsafeMutableRawBufferPointer.allocate(byteCount: pieceSize, alignment: 16)
        defer { piece.deallocate() }
        return packed.withUnsafeBytes { raw in
            var input = ZstdInput(source: raw.baseAddress, size: raw.count, position: 0)
            while true {
                var output = ZstdOutput(target: piece.baseAddress, size: piece.count, position: 0)
                let left = ZSTD_decompressStream(stream, &output, &input)
                guard ZSTD_isError(left) == 0 else { return false }
                if output.position > 0 { each(UnsafeRawBufferPointer(rebasing: piece[..<output.position])) }
                guard input.position == input.size else { continue }
                // 0: the frame is complete. More may still be waiting for room, otherwise the end is missing.
                if left == 0 { return true }
                if output.position < output.size { return false }
            }
        }
    }
}
