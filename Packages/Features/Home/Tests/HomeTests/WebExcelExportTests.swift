import UIKit
import XCTest
@testable import DesignSystem

final class WebExcelExportTests: XCTestCase {
    private let entry = URL(string: "https://example.org/shanben/#/group")!
    // 只用于验证容器初筛和字节传递。实际工作簿的生成和回读由 H5 的 SheetJS 测试覆盖。
    private let bytes = Data("PK\u{3}\u{4}[Content_Types].xml\0xl/workbook.xml".utf8)

    func testStagingIsUniqueAndPreservesBytes() throws {
        let a = try HTZExcelFile(base64: bytes.base64EncodedString(), name: "我的打卡.xlsx")
        defer { a.remove() }
        let b = try HTZExcelFile(base64: bytes.base64EncodedString(), name: "我的打卡.xlsx")
        defer { b.remove() }
        XCTAssertNotEqual(a.url, b.url)
        XCTAssertEqual(a.url.lastPathComponent, "我的打卡.xlsx")
        XCTAssertEqual(try Data(contentsOf: a.url), bytes)
        a.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.url.deletingLastPathComponent().path))
        XCTAssertEqual(try Data(contentsOf: b.url), bytes)
    }

    func testFileNamesAndInvalidData() {
        XCTAssertEqual(HTZExcelFile.fileName("  团队:甲/乙.XLSX  "), "团队_甲_乙.xlsx")
        XCTAssertEqual(HTZExcelFile.fileName(".."), "打卡统计.xlsx")
        let name = HTZExcelFile.fileName("../" + String(repeating: "名", count: 200) + ".txt")
        XCTAssertFalse(name.contains("/"))
        XCTAssertLessThanOrEqual(name.utf8.count, 185)
        XCTAssertTrue(name.hasSuffix(".xlsx"))
        for input in ["", "%bad", Data("PK\u{3}\u{4}other".utf8).base64EncodedString()] {
            XCTAssertThrowsError(try HTZExcelFile(base64: input, name: "表.xlsx"))
        }
    }

    @MainActor
    func testOnlyMainFrameOnEntrySiteCanExport() async {
        let bridge = HTZWebExcelExport(entryURL: entry)
        func allows(_ url: URL?, _ host: String = "example.org", port: Int = 0, main: Bool = true) -> Bool {
            bridge.allows(url, scheme: "https", host: host, port: port, mainFrame: main)
        }
        XCTAssertTrue(allows(URL(string: "https://example.org/shanben/?v=1#/statistics")))
        XCTAssertTrue(allows(URL(string: "https://example.org/shanben/index.html#/statistics"), port: 443))
        XCTAssertFalse(allows(entry, main: false))
        XCTAssertFalse(allows(entry, "other.org"))
        XCTAssertFalse(allows(entry, port: 8080))
        XCTAssertFalse(allows(URL(string: "https://example.org/other/")))
        XCTAssertFalse(allows(URL(string: "http://example.org/shanben/")))
        XCTAssertFalse(allows(nil))
    }

    @MainActor
    func testPickerResultsAndRepeatedCallbacks() async throws {
        let bridge = HTZWebExcelExport(entryURL: entry)
        let ready = expectation(description: "文件已准备好")
        var picker: UIDocumentPickerViewController?
        var replies: [[String: String]] = []
        bridge.export(base64: bytes.base64EncodedString(), name: "报表.xlsx", present: {
            picker = $0
            ready.fulfill()
            return true
        }, completion: { replies.append($0) })
        await fulfillment(of: [ready], timeout: 5)
        let controller = try XCTUnwrap(picker)
        XCTAssertTrue(replies.isEmpty)
        bridge.export(base64: bytes.base64EncodedString(), name: "第二份.xlsx", present: { _ in
            XCTFail("不应同时弹出两个选择器")
            return false
        }, completion: { XCTAssertEqual($0["status"], "failed") })
        bridge.documentPicker(controller, didPickDocumentsAt: [URL(fileURLWithPath: "/private/新名称.xlsx")])
        bridge.documentPickerWasCancelled(controller)
        XCTAssertEqual(replies, [["status": "saved", "fileName": "新名称.xlsx"]])
    }

    @MainActor
    func testCancelFailureAndLeavingPage() async {
        let bridge = HTZWebExcelExport(entryURL: entry)
        for status in ["cancelled", "failed"] {
            let done = expectation(description: status)
            bridge.export(base64: bytes.base64EncodedString(), name: "打卡.xlsx", present: { picker in
                if status == "failed" { return false }
                bridge.documentPickerWasCancelled(picker)
                return true
            }, completion: {
                XCTAssertEqual($0["status"], status)
                done.fulfill()
            })
            await fulfillment(of: [done], timeout: 5)
        }
        var replies: [String] = []
        bridge.export(base64: bytes.base64EncodedString(), name: "打卡.xlsx", present: { _ in
            XCTFail("页面退出后不应弹出选择器")
            return false
        }, completion: { replies.append($0["status"] ?? "") })
        bridge.uninstall()
        bridge.uninstall()
        XCTAssertEqual(replies, ["cancelled"])
    }
}
