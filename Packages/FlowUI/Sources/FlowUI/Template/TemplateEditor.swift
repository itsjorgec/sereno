// TemplateEditor — the template field of the inspector (DESIGN §8, §12 #16; PRD §11.6; D-14, D-15): a
// monospace 12 pt text view with atomic `{{ … }}` pills, hover values, double-click to edit a pill in place,
// and the reference autocomplete (#17) on `{{` and `|`. Catalyst only; the model it drives is UIKit-free.

#if canImport(UIKit)
    import FlowEngine
    import SwiftUI
    import UIKit

    /// A template field bound to the raw template string.
    ///
    /// ```swift
    /// TemplateEditor(text: $body, context: context, isMultiline: true, controller: bodyController)
    /// ```
    public struct TemplateEditor: UIViewRepresentable {
        @Binding var text: String
        let context: TemplateContext
        let isMultiline: Bool
        let label: String?
        let placeholder: String?
        let isInvalid: Bool
        let controller: TemplateEditorController?

        /// - Parameters:
        ///   - text: the raw template (`Brightness {{ trigger.value }}%`).
        ///   - context: scope, samples and declared shapes of the action being edited.
        ///   - isMultiline: ↩ inserts a newline; otherwise newlines are refused and pasted ones become spaces.
        ///   - label: the accessibility label, set on the text view itself (a SwiftUI label does not reach it).
        ///   - placeholder: muted text shown while the field is empty.
        ///   - isInvalid: forces the `danger` hairline (e.g. a config issue on the field); syntax errors in the
        ///     template set it on their own.
        ///   - controller: a handle for inserting references from the sample-event tree and tracking focus.
        public init(
            text: Binding<String>,
            context: TemplateContext,
            isMultiline: Bool = false,
            label: String? = nil,
            placeholder: String? = nil,
            isInvalid: Bool = false,
            controller: TemplateEditorController? = nil
        ) {
            _text = text
            self.context = context
            self.isMultiline = isMultiline
            self.label = label
            self.placeholder = placeholder
            self.isInvalid = isInvalid
            self.controller = controller
        }

        public func makeUIView(context _: Context) -> TemplateEditorView {
            let view = TemplateEditorView(raw: text, context: context, isMultiline: isMultiline)
            view.onRawChange = { raw in
                if raw != text {
                    text = raw
                }
            }
            view.label = label
            attach(view)
            return view
        }

        public func updateUIView(_ view: TemplateEditorView, context _: Context) {
            view.onRawChange = { raw in
                if raw != text {
                    text = raw
                }
            }
            view.update(raw: text, context: context, isMultiline: isMultiline)
            view.label = label
            view.placeholder = placeholder
            view.isInvalid = isInvalid
            attach(view)
        }

        public func sizeThatFits(
            _ proposal: ProposedViewSize,
            uiView: TemplateEditorView,
            context _: Context
        ) -> CGSize? {
            let width = proposal.width ?? DesignTokens.Metrics.inspectorWidth
            return CGSize(width: width, height: uiView.height(forWidth: width))
        }

        private func attach(_ view: TemplateEditorView) {
            guard let controller else { return }
            controller.insertHandler = { [weak view] path in view?.insert(path: path) }
            controller.focusHandler = { [weak view] in view?.focus() }
            view.onFocusChange = { [weak controller] focused in controller?.didChangeFocus(focused) }
            view.onReturn = { [weak controller] text, multiline, open, modifier in
                controller?.handleReturn(
                    text: text, isMultiline: multiline, isAutocompleteOpen: open, hasModifier: modifier
                ) ?? false
            }
        }
    }

    /// The editor's UIKit view: the chrome (fill, hairline, focus ring, error hairline) around the text view.
    public final class TemplateEditorView: UIView {
        private let textView: TemplateTextView
        private let placeholderLabel = UILabel()
        private let ring = CALayer()

        var onRawChange: ((String) -> Void)? {
            get { textView.onRawChange }
            set { textView.onRawChange = newValue }
        }

        var onFocusChange: ((Bool) -> Void)?

        /// The lone-↩ hook of the text view (D-138; `TemplateEditorController.onReturn`).
        var onReturn: ((String, Bool, Bool, Bool) -> Bool)? {
            get { textView.onReturn }
            set { textView.onReturn = newValue }
        }

        var label: String? {
            get { textView.accessibilityLabel }
            set { textView.accessibilityLabel = newValue }
        }

        var placeholder: String? {
            didSet {
                placeholderLabel.text = placeholder
                updateChrome()
            }
        }

        var isInvalid = false {
            didSet {
                if isInvalid != oldValue {
                    updateChrome()
                }
            }
        }

        private var wasFocused = false

        init(raw: String, context: TemplateContext, isMultiline: Bool) {
            textView = TemplateTextView(raw: raw, context: context, isMultiline: isMultiline)
            super.init(frame: .zero)
            layer.cornerRadius = DesignTokens.Radius.control
            layer.borderWidth = 1
            ring.cornerRadius = DesignTokens.Radius.control + 3
            ring.borderWidth = 3
            layer.addSublayer(ring)

            textView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(textView)
            placeholderLabel.font = TemplatePalette.font
            placeholderLabel.textColor = TemplatePalette.textTertiary
            placeholderLabel.isUserInteractionEnabled = false
            placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(placeholderLabel)
            NSLayoutConstraint.activate([
                textView.leadingAnchor.constraint(equalTo: leadingAnchor),
                textView.trailingAnchor.constraint(equalTo: trailingAnchor),
                textView.topAnchor.constraint(equalTo: topAnchor),
                textView.bottomAnchor.constraint(equalTo: bottomAnchor),
                placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
                placeholderLabel.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            ])
            textView.onChromeChange = { [weak self] in self?.updateChrome() }
            textView.onContentChange = { [weak self] in self?.invalidateIntrinsicContentSize() }
            let traits: [UITrait] = [UITraitUserInterfaceStyle.self]
            registerForTraitChanges(traits) { (view: TemplateEditorView, _: UITraitCollection) in
                view.updateChrome()
            }
            updateChrome()
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("TemplateEditorView is created in code")
        }

        func update(raw: String, context: TemplateContext, isMultiline: Bool) {
            textView.isMultiline = isMultiline
            textView.setContext(context)
            textView.setRaw(raw)
        }

        func insert(path: String) {
            textView.insert(path: path)
        }

        func focus() {
            textView.becomeFirstResponder()
        }

        /// The height the editor wants at `width`: its content, at least one line (three when multi-line).
        func height(forWidth width: CGFloat) -> CGFloat {
            let fitting = textView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            let line = ceil(TemplatePalette.font.lineHeight)
            let insets = textView.textContainerInset.top + textView.textContainerInset.bottom
            let minimum = (textView.isMultiline ? 3 * line : line) + insets + 2
            return max(ceil(fitting), minimum)
        }

        override public var intrinsicContentSize: CGSize {
            CGSize(width: UIView.noIntrinsicMetric, height: height(forWidth: bounds.width > 0 ? bounds.width : 300))
        }

        override public func layoutSubviews() {
            super.layoutSubviews()
            ring.frame = bounds.insetBy(dx: -3, dy: -3)
        }

        private func updateChrome() {
            let focused = textView.isFirstResponder
            let traits = traitCollection
            let invalid = isInvalid || textView.hasSyntaxError
            let edge: UIColor = if invalid {
                TemplatePalette.danger
            } else if focused {
                TemplatePalette.accent
            } else {
                TemplatePalette.border
            }
            backgroundColor = TemplatePalette.surfaceRaised
            layer.borderColor = edge.resolvedColor(with: traits).cgColor
            ring.borderColor = TemplatePalette.accentSoft.resolvedColor(with: traits).cgColor
            ring.isHidden = !focused
            placeholderLabel.isHidden = textView.state.raw.isEmpty == false || placeholder == nil
            if focused != wasFocused {
                wasFocused = focused
                onFocusChange?(focused)
            }
        }
    }

    // MARK: - Previews

    private struct TemplateEditorPreview: View {
        @State var single = TemplateFixtures.mixedTemplate
        @State var multi = "Temp {{ weather.body.main.temp | round: 1 }}°C\nLamps on: "
            + "{{ lamps.body.devices | filter: \"state == 'on'\" | count }}\n{{ save_row.row_id }} {{ nope | x }}"
        @State var empty = ""
        let controller = TemplateEditorController()

        var body: some View {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                Text("Single line").font(DesignTokens.Typography.subtitle)
                TemplateEditor(text: $single, context: TemplateFixtures.context, controller: controller)
                Text("Multi-line").font(DesignTokens.Typography.subtitle)
                TemplateEditor(text: $multi, context: TemplateFixtures.context, isMultiline: true)
                TemplateEditor(text: $empty, context: TemplateFixtures.context, placeholder: "Type {{ to reference")
                Button("Insert {{ now }}") { controller.insert(path: "now") }
                Text(single).font(DesignTokens.Typography.mono(11)).foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .padding()
            .frame(width: DesignTokens.Metrics.inspectorWidth)
            .background(DesignTokens.Colors.surface)
        }
    }

    #Preview("Template editor — light") {
        TemplateEditorPreview().preferredColorScheme(.light)
    }

    #Preview("Template editor — dark") {
        TemplateEditorPreview().preferredColorScheme(.dark)
    }
#endif
