import Foundation

/// Only developer-authored English literals are lookup keys. A title, filename,
/// system error or search term is always a value, even when it contains "%".
/// Numbered string arguments let each language choose the order of the values.
func localized(_ english: StaticString, _ values: any CustomStringConvertible...) -> String {
    let key = String(describing: english)
    let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    guard !values.isEmpty else { return format }
    return String(format: format, locale: Locale.current, arguments: values.map(\.description))
}
