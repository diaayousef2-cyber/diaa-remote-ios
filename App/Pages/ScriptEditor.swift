import SwiftUI
import UIKit

/// A plain text editor for scripts with light colouring; only colours change after typing, never text.
struct ScriptEditor: UIViewRepresentable {
  @Binding var text: String
  /// The line a problem is on, from 1; marked and scrolled to.
  var problem: Int?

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
    ScriptColors.paint(view.textStorage, problem: problem)
    return view
  }

  func updateUIView(_ view: UITextView, context: Context) {
    context.coordinator.parent = self
    if view.text != text {
      view.text = text
      ScriptColors.paint(view.textStorage, problem: problem)
    }
    if context.coordinator.problem != problem {
      context.coordinator.problem = problem
      ScriptColors.paint(view.textStorage, problem: problem)
      if let problem, let range = ScriptColors.range(of: problem, in: view.text) {
        view.scrollRangeToVisible(range)
      }
    }
  }

  final class Coordinator: NSObject, UITextViewDelegate {
    var parent: ScriptEditor
    var problem: Int?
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
      (#"\b(?:0x[0-9A-Fa-f]+|\d+(?:\.\d+)?(?:ms|s|m|h)?)\b"#, .dSuccess),
      (#"\b[A-Z][A-Za-z0-9]*(?=\s*\()"#, .dWarning),
      (#"\b(?:when|do|var|global|permanent|if|then|elseif|else|endif|while|endwhile|repeat|times|endrepeat|cycle|endcycle|break|stop|and|or|not|set|is|contains|end)\b"#, .dBlue),
      (#"\$[A-Za-z_][A-Za-z0-9_]*"#, .dSky),
      (#""(?:[^"\\\n]|\\.)*""#, .dHeat),
      (#"@"[^"\n]*""#, .dAccent),
      (##"#(?:"[^"\n]*"|\d+)"##, .dAmber),
      (#"(?m)//.*$"#, .dMuted),
    ]
    return list.compactMap { pattern, color in
      (try? NSRegularExpression(pattern: pattern)).map { ($0, UIColor(color)) }
    }
  }()

  /// Where a line is, from 1.
  static func range(of line: Int, in text: String) -> NSRange? {
    let text = text as NSString
    var at = 0
    var number = 1
    while at < text.length {
      let range = text.lineRange(for: NSRange(location: at, length: 0))
      if number == line { return range }
      at = NSMaxRange(range)
      number += 1
    }
    return nil
  }

  static func paint(_ storage: NSTextStorage, problem: Int? = nil) {
    let whole = NSRange(location: 0, length: storage.length)
    let text = storage.string
    storage.beginEditing()
    storage.setAttributes([.font: font, .foregroundColor: UIColor(Color.dText)], range: whole)
    for (regex, color) in rules {
      regex.enumerateMatches(in: text, range: whole) { match, _, _ in
        if let range = match?.range { storage.addAttribute(.foregroundColor, value: color, range: range) }
      }
    }
    if let problem, let range = range(of: problem, in: text) {
      let red = UIColor(Color.dDanger).withAlphaComponent(0.25)
      storage.addAttribute(.backgroundColor, value: red, range: range)
    }
    storage.endEditing()
  }
}
