import XCTest
import Foundation
@testable import GIFCore

final class LocalizationTests: XCTestCase {
    private var resources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
    }

    func testLanguageSelection() {
        XCTAssertEqual(L10n.resolveLanguage(preference: nil, preferred: "en-US"), "en")
        XCTAssertEqual(L10n.resolveLanguage(preference: nil, preferred: "fr"), "en")
        XCTAssertEqual(L10n.resolveLanguage(preference: "system", preferred: "zh-Hant-TW"), "zh-Hant")
        XCTAssertEqual(L10n.resolveLanguage(preference: "en", preferred: "zh-Hant"), "en")
        XCTAssertEqual(L10n.resolveLanguage(preference: "zh-Hant", preferred: "en"), "zh-Hant")
    }

    func testTranslationCatalogsAndInterpolation() throws {
        func catalog(_ language: String) throws -> [String: String] {
            let url = resources.appendingPathComponent("\(language).lproj/Localizable.strings")
            let data = try Data(contentsOf: url)
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
        }

        let english = try catalog("en")
        let chinese = try catalog("zh-Hant")
        XCTAssertEqual(Set(english.keys), Set(chinese.keys))
        XCTAssertGreaterThan(english.count, 300)
        for (key, value) in english {
            XCTAssertFalse(value.isEmpty, key)
            XCTAssertEqual(key.components(separatedBy: "%@").count, value.components(separatedBy: "%@").count, key)
            XCTAssertEqual(key.components(separatedBy: "%.2f").count, value.components(separatedBy: "%.2f").count, key)
            XCTAssertEqual(chinese[key], key)
        }

        let en = try XCTUnwrap(Bundle(url: resources.appendingPathComponent("en.lproj")))
        let zh = try XCTUnwrap(Bundle(url: resources.appendingPathComponent("zh-Hant.lproj")))
        XCTAssertEqual(L10n.localizedText("已選取 %@ 幀", arguments: ["3"], bundle: en), "Selected: 3")
        XCTAssertEqual(L10n.localizedText("已選取 %@ 幀", arguments: ["3"], bundle: zh), "已選取 3 幀")
        XCTAssertEqual(L10n.localizedText("%@ 幀可生成 · 略過 %@ 幀", arguments: ["8", "2"], bundle: en), "8 eligible · 2 skipped")
        XCTAssertEqual(String(format: L10n.localizedText("%.2f 秒", arguments: [], bundle: en), 1.5), "1.50 s")
    }
}
