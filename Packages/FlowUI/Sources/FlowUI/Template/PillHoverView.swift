// PillHoverView — the pill hover popover: expression, resolved sample value, JSON type tag, "declared shape"
// tag and the off-path / issue note (DESIGN §8; mockup 02 `#pillpop`). Catalyst only; never interactive.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    @MainActor
    final class PillHoverView: UIView {
        /// Popover width (mockup 02 `#pillpop`).
        static let width: CGFloat = 300

        private let expressionLabel = UILabel()
        private let valueLabel = UILabel()
        private let metaLabel = UILabel()

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            layer.cornerRadius = DesignTokens.Radius.panel
            layer.borderWidth = 1
            layer.shadowOffset = CGSize(width: 0, height: 8)
            layer.shadowRadius = 12
            backgroundColor = TemplatePalette.surfaceRaised

            expressionLabel.font = TemplatePalette.smallMonoFont
            expressionLabel.textColor = TemplatePalette.textSecondary
            expressionLabel.numberOfLines = 2
            expressionLabel.lineBreakMode = .byCharWrapping
            valueLabel.font = TemplatePalette.font
            valueLabel.textColor = TemplatePalette.textPrimary
            valueLabel.numberOfLines = 8
            valueLabel.lineBreakMode = .byTruncatingTail
            metaLabel.numberOfLines = 0

            let stack = UIStackView(arrangedSubviews: [expressionLabel, valueLabel, metaLabel])
            stack.axis = .vertical
            stack.spacing = 5
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            let padding = DesignTokens.Spacing.sp3
            NSLayoutConstraint.activate([
                widthAnchor.constraint(equalToConstant: Self.width),
                stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding),
                stack.topAnchor.constraint(equalTo: topAnchor, constant: DesignTokens.Spacing.sp2),
                stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padding),
            ])
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("PillHoverView is created in code")
        }

        func configure(_ info: PillHoverInfo, traits: UITraitCollection) {
            let dark = traits.userInterfaceStyle == .dark
            layer.borderColor = TemplatePalette.border.resolvedColor(with: traits).cgColor
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = dark ? 0.5 : 0.14
            expressionLabel.text = info.expression
            valueLabel.text = info.valueText
            valueLabel.textColor = info.state == .unknown ? TemplatePalette.textSecondary : TemplatePalette.textPrimary

            let meta = NSMutableAttributedString()
            let colors = TemplatePalette.colors(for: info.state)
            meta.append(tag(info.typeName, text: colors.text, fill: colors.fill))
            if info.isDeclared {
                meta.append(NSAttributedString(string: " "))
                meta.append(tag(
                    AutocompleteModel.declaredBadge,
                    text: TemplatePalette.textSecondary,
                    fill: TemplatePalette.surfaceActive
                ))
            }
            if let note = info.note {
                meta.append(NSAttributedString(string: "\n" + note, attributes: [
                    .font: TemplatePalette.metaFont,
                    .foregroundColor: TemplatePalette.textSecondary,
                ]))
            }
            metaLabel.attributedText = meta
            accessibilityLabel = "\(info.expression): \(info.valueText), \(info.typeName)"
        }

        private func tag(_ text: String, text color: UIColor, fill: UIColor) -> NSAttributedString {
            NSAttributedString(string: " \(text) ", attributes: [
                .font: UIFont.systemFont(ofSize: DesignTokens.Typography.fsXS, weight: .medium),
                .foregroundColor: color,
                .backgroundColor: fill,
            ])
        }
    }
#endif
