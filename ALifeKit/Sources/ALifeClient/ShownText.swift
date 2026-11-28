import Foundation

/// Text from a conversation as the panel shows it: the characters write in
/// Markdown, and so do their helpers, their tool calls and their requests
/// for a yes or no. Bold, italics, code and links are shown as such; line
/// breaks, headings and lists are left as written, so nothing is lost. Text
/// that isn't Markdown, or can't be read as it, is shown as it is.
public enum ShownText {
    public static func from(_ markdown: String) -> AttributedString {
        #if canImport(Darwin)
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        if let styled = try? AttributedString(markdown: markdown, options: options) {
            return styled
        }
        #endif
        // Foundation on Linux doesn't read Markdown, and the apps don't run there.
        return AttributedString(markdown)
    }
}
