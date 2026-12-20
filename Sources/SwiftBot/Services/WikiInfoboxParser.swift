import Foundation
import SwiftSoup

/// Reads label/value pairs from a wiki page's infobox. Covers the layouts the
/// big game wikis use: Fandom/wiki.gg portable infoboxes (rows, smart groups,
/// horizontal groups), wiki.gg "druid" boxes, table infoboxes (Minecraft,
/// Terraria) and div-row infoboxes (Warframe). Plain wikitables are only a
/// fallback, since their first two columns are rarely label and value.
enum WikiInfoboxParser {
    static let fieldLimit = 24

    static func fields(in root: Element) -> [WikiResultField] {
        var fields: [WikiResultField] = []
        var seen: Set<String> = []
        // A line break between values ("Weapon<br>Crafting material") would
        // otherwise run the words together.
        for lineBreak in (try? root.select(".portable-infobox br, [class*=infobox] br, .druid-row br").array()) ?? [] {
            _ = try? lineBreak.after(" ")
        }
        // Tag pills (Terraria's "Weapon" "Crafting material") and list items
        // are separate values; keep them readable as a list.
        let listItems = "[class*=infobox] .tags > :not(:first-child), [class*=infobox] li:not(:first-child), .portable-infobox li:not(:first-child)"
        for item in (try? root.select(listItems).array()) ?? [] {
            _ = try? item.before(", ")
        }

        func text(_ element: Element?) -> String {
            guard let element, let raw = try? element.text() else { return "" }
            return clean(raw)
        }

        func append(_ rawName: String, _ rawValue: String) {
            var name = clean(rawName)
                .replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: " :"))
            // Icon-only labels come through as their alt text, e.g. "<impact>".
            if name.hasPrefix("<"), name.hasSuffix(">"), name.count > 2 {
                let inner = String(name.dropFirst().dropLast())
                name = inner.prefix(1).uppercased() + inner.dropFirst()
            }
            let value = clean(rawValue)
                .replacingOccurrences(of: #"\[(\d+|note \d+|citation needed)\]"#, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !value.isEmpty, name.count <= 40, value.count <= 180,
                  name.caseInsensitiveCompare(value) != .orderedSame else { return }
            let key = name.lowercased().filter { $0.isLetter || $0.isNumber }
            guard !key.isEmpty, seen.insert(key).inserted else { return }
            fields.append(WikiResultField(name: name, value: value, inline: true))
        }

        func each(_ selector: String, _ body: (Element) -> Void) {
            guard let elements = try? root.select(selector) else { return }
            elements.array().forEach(body)
        }

        each(".portable-infobox .pi-item.pi-data") { item in
            append(text(try? item.select(".pi-data-label").first()), text(try? item.select(".pi-data-value").first()))
        }
        // Smart groups put labels and values in separate rows, joined by data-source.
        each(".portable-infobox .pi-smart-group") { group in
            var labels: [String: String] = [:]
            for label in (try? group.select(".pi-smart-data-label").array()) ?? [] {
                labels[(try? label.attr("data-source")) ?? ""] = text(label)
            }
            for value in (try? group.select(".pi-smart-data-value").array()) ?? [] {
                append(labels[(try? value.attr("data-source")) ?? ""] ?? "", text(value))
            }
        }
        each(".portable-infobox table.pi-horizontal-group") { table in
            let labels = ((try? table.select("thead th").array()) ?? []).map { text($0) }
            let values = ((try? table.select("tbody td").array()) ?? []).map { text($0) }
            zip(labels, values).forEach { append($0, $1) }
        }
        each(".druid-row") { row in
            append(text(try? row.select(".druid-label").first()), text(try? row.select(".druid-data").first()))
        }
        // A header row (th + th) is a section title, not a stat.
        each("[class*=infobox] tr") { row in
            let cells = row.children().array().filter { ["th", "td"].contains($0.tagName()) }
            guard cells.count >= 2, cells[1].tagName() == "td" else { return }
            append(text(cells[0]), text(cells[1]))
        }
        each(".infobox .row") { row in
            let children = row.children().array()
            append(text(children.first { $0.hasClass("label") }), text(children.first { $0.hasClass("value") }))
        }
        if fields.count < 3 {
            each("table.wikitable tr") { row in
                let cells = row.children().array().filter { ["th", "td"].contains($0.tagName()) }
                guard cells.count == 2 else { return }
                append(text(cells[0]), text(cells[1]))
            }
        }
        return Array(fields.prefix(fieldLimit))
    }

    static func fields(html: String, baseURL: String = "") -> [WikiResultField] {
        guard let document = try? SwiftSoup.parse(html, baseURL) else { return [] }
        return fields(in: document)
    }

    private static func clean(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\u{200C}", with: "")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
