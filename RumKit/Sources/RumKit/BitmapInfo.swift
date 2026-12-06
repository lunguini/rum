//
//  BitmapInfo.swift
//  RumKit
//
//  This file is part of Rum.
//
//  Rum is free software: you can redistribute it and/or modify it under the terms
//  of the GNU General Public License as published by the Free Software Foundation,
//  either version 3 of the License, or (at your option) any later version.
//
//  Rum is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
//  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
//  See the GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License along with Rum.
//  If not, see https://www.gnu.org/licenses/.
//

import Foundation
import AppKit

public struct BitmapInfoHeader: Hashable {
    public let size: UInt32
    public let width: Int32
    public let height: Int32
    public let planes: UInt16
    public let bitCount: UInt16
    public let compression: BitmapCompression
    public let sizeImage: UInt32
    public let xPelsPerMeter: Int32
    public let yPelsPerMeter: Int32
    public let clrUsed: UInt32
    public let clrImportant: UInt32

    public let originDirection: BitmapOriginDirection
    public let colorFormat: ColorFormat

    init(handle: FileHandle, offset: UInt64) {
        var offset = offset
        self.size = handle.extract(UInt32.self, offset: offset) ?? 0
        offset += 4
        self.width = handle.extract(Int32.self, offset: offset) ?? 0
        offset += 4
        self.height = handle.extract(Int32.self, offset: offset) ?? 0
        offset += 4
        self.planes = handle.extract(UInt16.self, offset: offset) ?? 0
        offset += 2
        self.bitCount = handle.extract(UInt16.self, offset: offset) ?? 0
        offset += 2
        self.compression = BitmapCompression(rawValue: handle.extract(UInt32.self, offset: offset) ?? 0) ?? .rgb
        offset += 4
        self.sizeImage = handle.extract(UInt32.self, offset: offset) ?? 0
        offset += 4
        self.xPelsPerMeter = handle.extract(Int32.self, offset: offset) ?? 0
        offset += 4
        self.yPelsPerMeter = handle.extract(Int32.self, offset: offset) ?? 0
        offset += 4
        self.clrUsed = handle.extract(UInt32.self, offset: offset) ?? 0
        offset += 4
        self.clrImportant = handle.extract(UInt32.self, offset: offset) ?? 0
        offset += 4

        self.originDirection = self.height < 0 ? .upperLeft : .bottomLeft
        self.colorFormat = ColorFormat(rawValue: bitCount) ?? .unknown
    }

    /// Largest side rendered from a bitmap icon; anything bigger is treated as malformed.
    static let maxDimension = 1024

    /// Width and height in pixels of the colour image, or `nil` when the header is malformed.
    /// Icon bitmaps store twice the height: the colour image, then the AND mask.
    var pixelSize: (width: Int, height: Int)? {
        let width = Int(width)
        let height = abs(Int(height)) / 2
        let valid = 1...Self.maxDimension
        guard valid.contains(width), valid.contains(height) else { return nil }
        return (width, height)
    }

    func renderBitmap(handle: FileHandle, offset: UInt64) -> NSImage? {
        guard let size = pixelSize else { return nil }
        var offset = offset
        let colorTable = buildColorTable(offset: &offset, handle: handle)

        // Each row is read in one go; rows are padded to a multiple of 4 bytes.
        let bytesPerRow = (size.width * Int(bitCount) + 31) / 32 * 4
        var rows: [[ColorQuad]] = []
        rows.reserveCapacity(size.height)
        for _ in 0..<size.height {
            var bytes = [UInt8](handle.bytes(count: bytesPerRow, offset: offset))
            if bytes.count < bytesPerRow {
                bytes += [UInt8](repeating: 0, count: bytesPerRow - bytes.count)
            }
            offset += UInt64(bytesPerRow)
            rows.append(decodeRow(bytes, width: size.width, colorTable: colorTable))
        }

        // Bottom-up bitmaps store the last row first.
        if originDirection == .bottomLeft {
            rows.reverse()
        }
        return constructImage(pixels: rows.flatMap { $0 }, width: size.width, height: size.height)
    }

    /// The pixels of one row. Empty for formats that aren't supported yet (1, 2 and 4 bits).
    private func decodeRow(_ bytes: [UInt8], width: Int, colorTable: [ColorQuad]) -> [ColorQuad] {
        switch colorFormat {
        case .indexed8:
            let clear = ColorQuad(red: 0, green: 0, blue: 0, alpha: 0)
            return bytes.prefix(width).map { Int($0) < colorTable.count ? colorTable[Int($0)] : clear }
        case .sampled16:
            // 5-5-5, blue in the low bits.
            return (0..<width).map { index in
                let sample = UInt16(bytes[index * 2]) | UInt16(bytes[index * 2 + 1]) << 8
                return ColorQuad(red: UInt8((sample >> 10) & 0x1F) << 3,
                                 green: UInt8((sample >> 5) & 0x1F) << 3,
                                 blue: UInt8(sample & 0x1F) << 3,
                                 alpha: 255)
            }
        case .sampled24:
            return (0..<width).map { index in
                let base = index * 3
                return ColorQuad(red: bytes[base + 2], green: bytes[base + 1], blue: bytes[base], alpha: 255)
            }
        case .sampled32:
            return (0..<width).map { index in
                let base = index * 4
                return ColorQuad(red: bytes[base + 2], green: bytes[base + 1], blue: bytes[base],
                                 alpha: bytes[base + 3])
            }
        case .indexed1, .indexed2, .indexed4, .unknown:
            return []
        }
    }

    /// Reads the palette, advancing `offset` past it. With `clrUsed` 0 an indexed bitmap has the
    /// full `2^bitCount` entries. At most 256 entries are read.
    func buildColorTable(offset: inout UInt64, handle: FileHandle) -> [ColorQuad] {
        let defaultCount = bitCount <= 8 ? 1 << Int(bitCount) : 0
        let count = min(clrUsed == 0 ? defaultCount : Int(clrUsed), 256)
        guard count > 0 else { return [] }

        var bytes = [UInt8](handle.bytes(count: count * 4, offset: offset))
        if bytes.count < count * 4 {
            bytes += [UInt8](repeating: 0, count: count * 4 - bytes.count)
        }
        offset += UInt64(count * 4)

        return (0..<count).map { index in
            let blue = bytes[index * 4]
            let green = bytes[index * 4 + 1]
            let red = bytes[index * 4 + 2]
            return ColorQuad(red: red, green: green, blue: blue,
                             alpha: Int(red) + Int(green) + Int(blue) == 0 ? 0 : 255)
        }
    }

    func constructImage(pixels: [ColorQuad], width: Int, height: Int) -> NSImage? {
        guard !pixels.isEmpty, pixels.count == width * height else { return nil }
        var pixels = pixels
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)
        let quadStride = MemoryLayout<ColorQuad>.stride

        guard let providerRef = CGDataProvider(data: Data(bytes: &pixels,
                                                          count: pixels.count * quadStride) as CFData),
              let cgImg = CGImage(width: width,
                                  height: height,
                                  bitsPerComponent: 8,
                                  bitsPerPixel: 32,
                                  bytesPerRow: width * quadStride,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: bitmapInfo,
                                  provider: providerRef,
                                  decode: nil,
                                  shouldInterpolate: true,
                                  intent: .defaultIntent) else {
            return nil
        }
        return NSImage(cgImage: cgImg, size: .zero)
    }
}

public struct ColorQuad {
    var red: UInt8
    var green: UInt8
    var blue: UInt8
    var alpha: UInt8
}

public enum BitmapCompression: UInt32 {
    case rgb = 0x0000
    case rle8 = 0x0001
    case rle4 = 0x0002
    case bitfields = 0x0003
    case jpeg = 0x0004
    case png = 0x0005
    case alphaBitfields = 0x0006
    case cmyk = 0x000B
    case cmykRle8 = 0x000C
    case cmykRle4 = 0x000D
}

public enum BitmapOriginDirection {
    case bottomLeft
    case upperLeft
}

public enum ColorFormat: UInt16 {
    case unknown = 0
    case indexed1 = 1
    case indexed2 = 2
    case indexed4 = 4
    case indexed8 = 8
    case sampled16 = 16
    case sampled24 = 24
    case sampled32 = 32
}
