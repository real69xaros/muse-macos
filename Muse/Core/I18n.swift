import Foundation

/// Same translation tables as the desktop and Android apps: Greek source text → en / ru / sq.
/// Keys may contain `{}` placeholders ("{} τραγούδια"); formatted strings are matched back to them.
enum L10n {
    static let languages: [(code: String, name: String)] = [("el", "Ελληνικά"), ("en", "English"), ("ru", "Русский"), ("sq", "Shqip")]

    static var lang: String = "el" {
        didSet { load() }
    }
    static var table: [String: String] = [:]
    static var templates: [(parts: [String], value: String)] = []

    static func load() {
        table = [:]
        templates = []
        guard lang != "el",
              let url = Bundle.main.url(forResource: lang, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
        else { return }
        table = dict
        templates = dict.filter { $0.key.contains("{}") }.map { (parts: $0.key.components(separatedBy: "{}"), value: $0.value) }
    }

    /// Saved choice, else the phone's language (Greek phones get Greek, everyone else English).
    static func initial() -> String {
        if let saved = UserDefaults.standard.string(forKey: "lang"), languages.contains(where: { $0.code == saved }) {
            return saved
        }
        let pref = Locale.preferredLanguages.first?.prefix(2).lowercased() ?? "en"
        return languages.contains(where: { $0.code == pref }) ? String(pref) : "en"
    }
}

func tr(_ s: String) -> String {
    if L10n.lang == "el" || s.isEmpty { return s }
    if let v = L10n.table[s] { return v }
    for t in L10n.templates {
        if let caps = capture(t.parts, s) {
            return fill(t.value, caps)
        }
    }
    return s
}

private func capture(_ parts: [String], _ s: String) -> [String]? {
    guard parts.count >= 2, s.hasPrefix(parts[0]) else { return nil }
    var rest = Substring(s.dropFirst(parts[0].count))
    var caps: [String] = []
    for i in 1..<parts.count {
        let p = parts[i]
        if i == parts.count - 1 {
            if p.isEmpty {
                caps.append(String(rest))
                return caps
            }
            guard rest.hasSuffix(p) else { return nil }
            caps.append(String(rest.dropLast(p.count)))
            return caps
        }
        if p.isEmpty { return nil }
        guard let r = rest.range(of: p) else { return nil }
        caps.append(String(rest[rest.startIndex..<r.lowerBound]))
        rest = rest[r.upperBound...]
    }
    return caps
}

private func fill(_ template: String, _ caps: [String]) -> String {
    var out = template
    for (i, c) in caps.enumerated() {
        out = out.replacingOccurrences(of: "{\(i)}", with: c)
    }
    var idx = 0
    while let r = out.range(of: "{}") {
        out.replaceSubrange(r, with: idx < caps.count ? caps[idx] : "")
        idx += 1
    }
    return out
}
