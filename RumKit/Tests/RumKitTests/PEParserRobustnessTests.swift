//
//  PEParserRobustnessTests.swift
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

import XCTest
@testable import RumKit

/// Malformed PE data must not crash or hang the parser (it runs in the QuickLook extension).
final class PEParserRobustnessTests: XCTestCase {
    private var fileURLs: [URL] = []

    override func tearDown() {
        for url in fileURLs { try? FileManager.default.removeItem(at: url) }
        fileURLs = []
        super.tearDown()
    }

    /// Writes `data` to a temporary file and opens it for reading.
    private func handle(for data: Data) throws -> FileHandle {
        let url = FileManager.default.temporaryDirectory.appending(path: "pe-\(UUID().uuidString).bin")
        try data.write(to: url)
        fileURLs.append(url)
        let handle = try FileHandle(forReadingFrom: url)
        addTeardownBlock { try? handle.close() }
        return handle
    }

    private func append<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    // MARK: - FileHandle.extract

    func testExtractReturnsNilOnShortRead() throws {
        let handle = try handle(for: Data([0x01, 0x02]))
        XCTAssertNil(handle.extract(UInt32.self, offset: 0))
        XCTAssertNil(handle.extract(UInt16.self, offset: 1))
        XCTAssertNil(handle.extract(UInt8.self, offset: 10))
        XCTAssertEqual(handle.extract(UInt16.self, offset: 0), 0x0201)
    }

    // MARK: - ResourceDirectoryTable

    /// A directory table with one ID entry pointing at the subdirectory at `target`.
    private func table(pointingTo target: UInt32) -> Data {
        var data = Data()
        append(&data, UInt32(0))   // characteristics
        append(&data, UInt32(0))   // timeDateStamp
        append(&data, UInt16(0))   // major version
        append(&data, UInt16(0))   // minor version
        append(&data, UInt16(0))   // named entries
        append(&data, UInt16(1))   // ID entries
        append(&data, ResourceType.icon.rawValue)
        append(&data, target | 0x8000_0000)
        return data
    }

    private func depth(of table: ResourceDirectoryTable) -> Int {
        1 + (table.subtables.map(depth(of:)).max() ?? 0)
    }

    func testSelfReferencingSubdirectoryTerminates() throws {
        let handle = try handle(for: table(pointingTo: 0))
        let root = ResourceDirectoryTable(handle: handle, pointerToRawData: 0, types: nil)
        XCTAssertEqual(depth(of: root), 1)
    }

    func testCycleBetweenTablesTerminates() throws {
        // Table A (offset 0) points to table B (offset 24), which points back to A.
        let data = table(pointingTo: 24) + table(pointingTo: 0)
        let root = ResourceDirectoryTable(handle: try handle(for: data), pointerToRawData: 0, types: nil)
        XCTAssertEqual(depth(of: root), 2)
    }

    func testDeepChainIsCut() throws {
        var data = Data()
        for index in 1...40 {
            data += table(pointingTo: UInt32(index * 24))
        }
        let root = ResourceDirectoryTable(handle: try handle(for: data), pointerToRawData: 0, types: nil)
        XCTAssertEqual(depth(of: root), ResourceDirectoryTable.maxDepth + 1)
    }

    // MARK: - BitmapInfoHeader

    private func bitmapHeader(width: Int32, height: Int32, bitCount: UInt16, clrUsed: UInt32 = 0) -> Data {
        var data = Data()
        append(&data, UInt32(40))
        append(&data, width)
        append(&data, height)
        append(&data, UInt16(1))
        append(&data, bitCount)
        append(&data, UInt32(0))   // compression
        append(&data, UInt32(0))   // sizeImage
        append(&data, Int32(0))
        append(&data, Int32(0))
        append(&data, clrUsed)
        append(&data, UInt32(0))
        return data
    }

    private func render(_ data: Data) throws -> NSImage? {
        let handle = try handle(for: data)
        let header = BitmapInfoHeader(handle: handle, offset: 0)
        return header.renderBitmap(handle: handle, offset: UInt64(header.size))
    }

    func testNegativeAndHugeSizesDontTrap() throws {
        for (width, height) in [(Int32(-16), Int32(32)), (16, -1), (16, Int32.min), (Int32.min, 32),
                                (0, 0), (Int32.max, Int32.max), (16, 1)] {
            let data = bitmapHeader(width: width, height: height, bitCount: 32) + Data(repeating: 0xFF, count: 64)
            XCTAssertNil(try render(data), "\(width)x\(height)")
        }
    }

    func testRendersTopDownBitmapWithNegativeHeight() throws {
        // 2x2, 32-bit, top-down (negative height); the AND mask doubles the height.
        var data = bitmapHeader(width: 2, height: -4, bitCount: 32)
        data += Data(repeating: 0x80, count: 2 * 2 * 4)
        let image = try XCTUnwrap(try render(data))
        XCTAssertEqual(image.size, NSSize(width: 2, height: 2))
    }

    func testTruncatedPixelDataRenders() throws {
        // 16x16, 24-bit, with only part of the pixel data present.
        var data = bitmapHeader(width: 16, height: 32, bitCount: 24)
        data += Data(repeating: 0x40, count: 100)
        let image = try XCTUnwrap(try render(data))
        XCTAssertEqual(image.size, NSSize(width: 16, height: 16))
    }

    func testIndexedBitmapWithDefaultPalette() throws {
        // 4x2, 8-bit with clrUsed 0: a full 256-entry palette precedes the pixels.
        var data = bitmapHeader(width: 4, height: 4, bitCount: 8)
        for index in 0..<256 {
            data += Data([UInt8(index), UInt8(index), UInt8(index), 0])
        }
        data += Data([1, 2, 3, 4, 5, 6, 7, 8])
        let image = try XCTUnwrap(try render(data))
        XCTAssertEqual(image.size, NSSize(width: 4, height: 2))
    }
}
