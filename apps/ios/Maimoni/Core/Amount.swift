import Foundation

struct Amount {
    let value: Double
    let expression: String?

    init?(_ text: String) {
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard source.count <= 200 else { return nil }
        let plain = source.hasPrefix("=") ? String(source.dropFirst()) : source
        let clean = plain.replacingOccurrences(of: "R$", with: "").filter {
            !$0.isWhitespace && !"$€£¥₹".contains($0)
        }
        var parser = Parser(rest: clean[...])
        guard let result = parser.sum(), parser.rest.isEmpty, result.isFinite,
              abs(result) <= 999_999_999_999.99 else { return nil }
        value = cents(result)
        expression = clean.dropFirst().contains(where: { "+-*/()".contains($0) }) ? plain : nil
    }

    private struct Parser {
        var rest: Substring

        mutating func sum() -> Double? {
            guard var value = product() else { return nil }
            while let op = rest.first, op == "+" || op == "-" {
                rest.removeFirst()
                guard let rhs = product() else { return nil }
                value = op == "+" ? value + rhs : value - rhs
            }
            return value
        }

        mutating func product() -> Double? {
            guard var value = factor() else { return nil }
            while let op = rest.first, op == "*" || op == "/" {
                rest.removeFirst()
                guard let rhs = factor() else { return nil }
                value = op == "*" ? value * rhs : value / rhs
            }
            return value
        }

        mutating func factor() -> Double? {
            guard let first = rest.first else { return nil }
            if first == "-" || first == "+" {
                rest.removeFirst()
                return factor().map { first == "-" ? -$0 : $0 }
            }
            if first == "(" {
                rest.removeFirst()
                guard let value = sum(), rest.first == ")" else { return nil }
                rest.removeFirst()
                return value
            }
            let number = rest.prefix { $0.isNumber || $0 == "." || $0 == "," }
            rest = rest.dropFirst(number.count)
            let grouped = number.range(of: #"^\d{1,3}(\.\d{3})+(,\d+)?$"#, options: .regularExpression) != nil
            let digits = grouped ? number.replacingOccurrences(of: ".", with: "") : String(number)
            return Double(digits.replacingOccurrences(of: ",", with: "."))
        }
    }
}
