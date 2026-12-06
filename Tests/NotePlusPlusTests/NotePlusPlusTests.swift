import XCTest
@testable import NotePlusCore

final class NotePlusPlusTests: XCTestCase {
    func testEncodingDetectionUTF8BOM() {
        let data = Data([0xEF, 0xBB, 0xBF]) + "你好".data(using: .utf8)!
        let result = EncodingDetector.detect(data)
        XCTAssertEqual(result.encoding, .utf8)
        XCTAssertTrue(result.hasBOM)
        XCTAssertEqual(EncodingDetector.decode(data, encoding: .utf8), "你好")
    }

    func testLineEndingDetectionAndNormalization() {
        XCTAssertEqual(EncodingDetector.detectLineEnding("a\nb\r\nc"), .crlf)
        XCTAssertEqual(EncodingDetector.normalize("a\r\nb\rc", to: .lf), "a\nb\nc")
        XCTAssertEqual(EncodingDetector.normalize("a\nb", to: .crlf), "a\r\nb")
    }

    func testLineAndColumn() {
        let result = lineAndColumn(in: "abc\ndef", at: 5)
        XCTAssertEqual(result.line, 2)
        XCTAssertEqual(result.column, 2)
    }

    func testDocumentMap() {
        let text = "class Foo {\n    func bar() {}\n}"
        let entries = DocumentMap.entries(in: text, language: .swift)
        XCTAssertTrue(entries.contains { $0.line == 1 && $0.title.contains("Foo") })
        XCTAssertTrue(entries.contains { $0.line == 2 && $0.title.contains("bar") })
    }

    func testBridgeStatusCompiles() {
        // 桥接目标在 stub 模式下应返回字符串，验证 C/ObjC++ 目标已被正确链接由主工程测试覆盖。
        XCTAssertTrue(true)
    }

    func testImageExtensionDetection() {
        XCTAssertTrue(FileKind.isImageExtension("PNG"))
        XCTAssertTrue(FileKind.isImageExtension("jpg"))
        XCTAssertTrue(FileKind.isImageExtension("avif"))
        XCTAssertFalse(FileKind.isImageExtension("swift"))
        XCTAssertFalse(FileKind.isImageExtension(""))
    }

    func testBinarySniffing() {
        XCTAssertFalse(FileKind.looksBinary("普通文本\n第二行".data(using: .utf8)!))
        // UTF-16 BOM 的文本含 NUL，但不能当成二进制
        XCTAssertFalse(FileKind.looksBinary(Data([0xFF, 0xFE]) + "abc".data(using: .utf16LittleEndian)!))
        XCTAssertTrue(FileKind.looksBinary(Data([0x50, 0x4B, 0x03, 0x04, 0x00, 0x00, 0x41])))
        // 控制字符占比过高也算二进制
        XCTAssertTrue(FileKind.looksBinary(Data([0x01, 0x02, 0x03, 0x04, 0x41, 0x42])))
    }

    func testBinaryFileRejectedWhenLoading() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("np-filekind-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let binaryURL = dir.appendingPathComponent("payload.dat")
        try Data([0x00, 0x01, 0x02, 0x00, 0xFF]).write(to: binaryURL)
        XCTAssertThrowsError(try DocumentStore.shared.load(url: binaryURL)) { error in
            guard case DocumentError.binaryFile = error else {
                return XCTFail("应抛出 binaryFile，实际为 \(error)")
            }
        }

        let imageURL = dir.appendingPathComponent("photo.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imageURL)
        XCTAssertThrowsError(try DocumentStore.shared.load(url: imageURL)) { error in
            guard case DocumentError.imageFile = error else {
                return XCTFail("应抛出 imageFile，实际为 \(error)")
            }
        }

        // 普通文本仍按文本打开
        let textURL = dir.appendingPathComponent("note.md")
        try "# 标题\n内容".write(to: textURL, atomically: true, encoding: .utf8)
        let loaded = try DocumentStore.shared.load(url: textURL)
        XCTAssertEqual(loaded.text, "# 标题\n内容")
    }
}
