import Foundation

/// Small, forgiving helpers for the HTML that arrives inside feeds.
enum HTMLText {
    static func plain(_ html: String) -> String {
        var s = replace(html, #"(?is)<(script|style|noscript)\b.*?</\1\s*>"#, " ")
        s = replace(s, #"(?s)<!--.*?-->"#, " ")
        s = replace(s, #"(?i)</?(p|div|br|li|ul|ol|h[1-6]|blockquote|tr|td|figure|figcaption|pre)\b[^>]*>"#, " ")
        s = replace(s, #"<[^>]+>"#, "")
        s = decodeEntities(s)
        return replace(s, #"\s+"#, " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Plain text, one entry per block, without pictures and their captions.
    static func paragraphs(_ html: String) -> [String] {
        let html = replace(html, #"(?is)<(figure|table)\b.*?</\1\s*>"#, "")
        return replace(html, #"(?i)</?(p|div|li|ul|ol|h[1-6]|blockquote|pre)\b[^>]*>|<br\s*/?>\s*<br\s*/?>"#, "\u{1}")
            .split(separator: "\u{1}").map { plain(String($0)) }.filter { !$0.isEmpty }
    }

    static func wordCount(_ text: String) -> Int {
        // Chinese and Japanese don't put spaces between words, which average about two characters.
        text.split(whereSeparator: \.isWhitespace).count + unspacedCount(text) / 2
    }

    static func unspacedCount(_ text: String) -> Int {
        text.unicodeScalars.count { (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) }
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "ndash": "–", "mdash": "—",
        "hellip": "…", "bull": "•", "middot": "·", "copy": "©", "reg": "®", "trade": "™",
        "deg": "°", "euro": "€", "pound": "£", "times": "×", "eacute": "é", "egrave": "è",
        "aacute": "á", "agrave": "à", "ouml": "ö", "auml": "ä", "uuml": "ü", "szlig": "ß",
        "ntilde": "ñ", "ccedil": "ç", "iacute": "í", "oacute": "ó", "uacute": "ú",
        "shy": "", "zwnj": "", "laquo": "«", "raquo": "»",
    ]

    /// One pass, so "&amp;lt;" becomes "&lt;" and not "<".
    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        out.reserveCapacity(s.count)
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "&", let end = s[i...].prefix(12).firstIndex(of: ";") {
                let name = String(s[s.index(after: i)..<end])
                var value: String?
                if name.hasPrefix("#") {
                    let digits = name.dropFirst()
                    let code = digits.lowercased().hasPrefix("x")
                        ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                    value = code.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else {
                    value = named[name]
                }
                if let value {
                    out += value
                    i = s.index(after: end)
                    continue
                }
            }
            out.append(s[i])
            i = s.index(after: i)
        }
        return out
    }

    static func attribute(_ name: String, in tag: String) -> String? {
        // "src" must not match inside "data-src".
        let pattern = #"(?is)(?<![\w-])"# + name + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
        for group in 1...3 {
            if let r = Range(m.range(at: group), in: tag) { return decodeEntities(String(tag[r])) }
        }
        return nil
    }

    static func tags(_ name: String, in html: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "(?is)<" + name + #"\b[^>]*>"#) else { return [] }
        return regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
            .compactMap { Range($0.range, in: html).map { String(html[$0]) } }
    }

    /// First picture that isn't a tracking pixel.
    static func firstImage(in html: String, base: URL?) -> String? {
        for tag in tags("img", in: html) {
            if let w = attribute("width", in: tag).flatMap({ Int($0) }), w < 60 { continue }
            if let h = attribute("height", in: tag).flatMap({ Int($0) }), h < 60 { continue }
            // Pages that load pictures late keep the real address elsewhere.
            guard let src = [attribute("data-src", in: tag), attribute("src", in: tag)].compactMap({ $0 })
                .first(where: { !$0.isEmpty && !$0.hasPrefix("data:") }),
                  let url = resolve(src, base: base) else { continue }
            return url
        }
        return nil
    }

    static func resolve(_ string: String, base: URL?) -> String? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed, relativeTo: base)?.absoluteURL,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        return url.absoluteString
    }

    static func replace(_ s: String, _ pattern: String, _ with: String) -> String {
        s.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
    }
}
