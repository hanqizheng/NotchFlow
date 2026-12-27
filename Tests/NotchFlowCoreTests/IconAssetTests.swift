import AppKit
import XCTest

final class IconAssetTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    func testMenuBarSymbolsUseBlackAndAlphaAtBothScales() throws {
        let menu = root.appendingPathComponent("Sources/NotchFlowApp/Resources/MenuBar")
        for scale in [1, 2] {
            var symbols: [Data] = []
            for name in ["MenuBarTemplate", "MenuBarHiddenTemplate"] {
                let file = name + (scale == 1 ? ".png" : "@2x.png")
                let data = try Data(contentsOf: menu.appendingPathComponent(file))
                symbols.append(data)
                let image = try XCTUnwrap(NSBitmapImageRep(data: data))
                XCTAssertEqual(image.pixelsWide, 18 * scale)
                XCTAssertEqual(image.pixelsHigh, 18 * scale)
                XCTAssertTrue(image.hasAlpha)
                var clear = false, solid = false
                for y in 0..<image.pixelsHigh {
                    for x in 0..<image.pixelsWide {
                        let color = try XCTUnwrap(image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                        if color.alphaComponent == 0 {
                            clear = true
                            continue
                        }
                        if color.alphaComponent == 1 { solid = true }
                        XCTAssertLessThan(max(color.redComponent, color.greenComponent, color.blueComponent), 0.001)
                    }
                }
                XCTAssertTrue(clear && solid)
            }
            XCTAssertNotEqual(symbols[0], symbols[1])
        }
    }

    func testComposerLayersMatchGeometricDrawing() throws {
        struct Document: Decodable {
            struct Group: Decodable {
                struct Layer: Decodable {
                    let glass: Bool
                    let file: String
                    enum CodingKeys: String, CodingKey { case glass, file = "image-name" }
                }
                let layers: [Layer]
            }
            let groups: [Group]
        }
        let assets = root.appendingPathComponent("assets")
        let source = assets.appendingPathComponent("AppIcon.icon")
        let document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: source.appendingPathComponent("icon.json")))
        let layers = document.groups.flatMap(\.layers)
        XCTAssertEqual(layers.map(\.file), ["3-wave3.svg", "2-wave2.svg", "1-wave1.svg"])
        let drawing = try String(contentsOf: assets.appendingPathComponent("NotchFlow-Geometry.svg"), encoding: .utf8)
        let artwork = try XCTUnwrap(drawing.components(separatedBy: "id=\"artwork\"").last)
        for layer in layers {
            XCTAssertTrue(layer.glass)
            let svg = try String(contentsOf: source.appendingPathComponent("Assets/\(layer.file)"), encoding: .utf8)
            let path = try XCTUnwrap(svg.components(separatedBy: " d=\"").dropFirst().first?.split(separator: "\"").first)
            XCTAssertTrue(artwork.contains(path))
            XCTAssertTrue(path.contains(" A ") && path.contains(" L ") && path.hasSuffix(" Z"))
            XCTAssertFalse(path.contains(" C "))
        }
        let preview = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: assets.appendingPathComponent("AppIcon.png"))))
        XCTAssertEqual(preview.pixelsWide, 1024)
        XCTAssertEqual(preview.pixelsHigh, 1024)
    }
}
