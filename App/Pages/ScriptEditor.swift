import SwiftUI
import UIKit

/// A plain text editor for scripts with light colouring; only colours change after typing, never text.
struct ScriptEditor: UIViewRepresentable {
  @Binding var text: String

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> UITextView {
    let view = UITextView()
    view.delegate = context.coordinator
    view.backgroundColor = .clear
    view.font = ScriptColors.font
    view.textColor = UIColor(Color.dText)
    view.adjustsFontForContentSizeCategory = true
    view.autocorrectionType = .no
    view.autocapitalizationType = .none
    view.spellCheckingType = .no
    view.smartQuotesType = .no
    view.smartDashesType = .no
    view.smartInsertDeleteType = .no
    view.alwaysBounceVertical = true
    view.keyboardDismissMode = .interactive
    view.textContainerInset = UIEdgeInsets(top: 14, left: 8, bottom: 14, right: 8)
    view.isFindInteractionEnabled = true
    view.accessibilityLabel = "Script"
    view.text = text
    ScriptColors.paint(view.textStorage)
    return view
  }

  func updateUIView(_ view: UITextView, context: Context) {
    context.coordinator.parent = self
    if view.text != text {
      view.text = text
      ScriptColors.paint(view.textStorage)
    }
  }

  final class Coordinator: NSObject, UITextViewDelegate {
    var parent: ScriptEditor
    private var pause: DispatchWorkItem?

    init(_ parent: ScriptEditor) { self.parent = parent }

    func textViewDidChange(_ view: UITextView) {
      parent.text = view.text
      pause?.cancel()
      let work = DispatchWorkItem { [weak view] in
        // Not while an input method is still composing.
        guard let view, view.markedTextRange == nil else { return }
        ScriptColors.paint(view.textStorage)
      }
      pause = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }
  }
}

private enum ScriptColors {
  static var font: UIFont {
    UIFontMetrics(forTextStyle: .callout).scaledFont(for: .monospacedSystemFont(ofSize: 14, weight: .regular))
  }

  private static let rules: [(NSRegularExpression, UIColor)] = {
    let list: [(String, Color)] = [
      (#"\b\d+(?:\.\d+)?\b"#, .dWarning),
      (#"\b[A-Za-z_][A-Za-z0-9_]*(?=\s*\()"#, .dBlue),
      (#"(?i)\b(?:if|else|elseif|while|for|repeat|until|when|every|wait|return|stop|break|continue|and|or|not|true|false|null|global|var|let)\b"#, .dPurple),
      (#"\$[A-Za-z_][A-Za-z0-9_]*"#, .dAccent),
      (#""(?:[^"\\\n]|\\.)*""#, .dSuccess),
      (#"(?m)(?://|#).*$"#, .dMuted),
    ]
    return list.compactMap { pattern, color in
      (try? NSRegularExpression(pattern: pattern)).map { ($0, UIColor(color)) }
    }
  }()

  static func paint(_ storage: NSTextStorage) {
    let whole = NSRange(location: 0, length: storage.length)
    let text = storage.string
    storage.beginEditing()
    storage.setAttributes([.font: font, .foregroundColor: UIColor(Color.dText)], range: whole)
    for (regex, color) in rules {
      regex.enumerateMatches(in: text, range: whole) { match, _, _ in
        if let range = match?.range { storage.addAttribute(.foregroundColor, value: color, range: range) }
      }
    }
    storage.endEditing()
  }
}
