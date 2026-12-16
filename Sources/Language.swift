import Foundation

let isItalian = Locale.preferredLanguages.first?.hasPrefix("it") ?? false
func L(_ it: String, _ en: String) -> String { isItalian ? it : en }
