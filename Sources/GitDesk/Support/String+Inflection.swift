import Foundation

extension String {
    /// A localized string with automatic grammar agreement applied, e.g.
    /// `String(inflecting: "Stage ^[\(count) Line](inflect: true)")` → "Stage 2 Lines".
    ///
    /// `String(localized:)` alone does not process the `^[…](inflect: true)` markup; only
    /// `AttributedString(localized:)` and `Text` do.
    init(inflecting resource: LocalizedStringResource) {
        self = String(AttributedString(localized: resource).characters)
    }
}
