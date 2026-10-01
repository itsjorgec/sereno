// NodeLayer+States — the node states of DESIGN §3 (hover, selected, dragging, drop target, on path, dimmed),
// the revealed `error` port, and the run decorations of DESIGN §9 (duration label, running pulse).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    extension NodeLayer {
        /// Hover = hairline `borderStrong`; selected/dragging = 2 pt `accent` ring; drop target = accent ring
        /// + 6 pt `accentSoft` halo; on path = `accentSoft` ring; dimmed = 35% (DESIGN §3, D-23).
        @MainActor
        func setState(_ new: NodeVisualState, style: LayerTreeStyle) {
            guard new != state else { return }
            let old = state
            state = new
            if old.errorPortRevealed != new.errorPortRevealed {
                setErrorPortRevealed(new.errorPortRevealed, style: style)
            }
            if old.durationText != new.durationText {
                setDuration(new.durationText, style: style)
            }
            if old.pulses != new.pulses {
                setPulsing(new.pulses, style: style)
            }
            if old.dimmed != new.dimmed {
                applyEnabled(style: style)
            }
            applyState(style: style)
        }

        @MainActor
        func applyState(style: LayerTreeStyle) {
            borderColor = state.hovered && !state.selected ? style.borderStrong : style.border
            if node?.enabled == false {
                borderWidth = 0
            }
            let ringColor: CGColor? = if state.dropTarget || state.selected || state.dragging {
                style.accent
            } else if state.onPath {
                style.accentSoft
            } else {
                nil
            }
            if let ringColor {
                let ring = ensureRing()
                ring.borderColor = ringColor
                ring.isHidden = false
            } else {
                ring?.isHidden = true
            }
            if state.dropTarget {
                let halo = ensureHalo()
                halo.borderColor = style.accentSoft
                halo.isHidden = false
            } else {
                halo?.isHidden = true
            }
            if state.dragging {
                shadowOffset = CGSize(width: 0, height: 8)
                shadowRadius = 12
                styledShadowOpacity = shadowPath == nil ? 0 : style.dragShadowOpacity
            } else {
                shadowOffset = CGSize(width: 0, height: 1.5)
                shadowRadius = 3
                styledShadowOpacity = shadowPath == nil ? 0 : style.shadowOpacity
            }
            shadowOpacity = isDetailed ? styledShadowOpacity : 0
        }

        func ensureRing() -> CALayer {
            if let ring {
                return ring
            }
            let ring = CALayer()
            let inset = -NodeMetrics.selectionRing
            ring.frame = bounds.insetBy(dx: inset, dy: inset)
            ring.cornerRadius = CanvasGeometry.nodeCornerRadius + NodeMetrics.selectionRing
            ring.borderWidth = NodeMetrics.selectionRing
            addSublayer(ring)
            self.ring = ring
            return ring
        }

        func ensureHalo() -> CALayer {
            if let halo {
                return halo
            }
            let halo = CALayer()
            let inset = -(NodeMetrics.selectionRing + NodeMetrics.dropHalo)
            halo.frame = bounds.insetBy(dx: inset, dy: inset)
            halo.cornerRadius = CanvasGeometry.nodeCornerRadius - inset
            halo.borderWidth = NodeMetrics.dropHalo
            insertSublayer(halo, at: 0)
            self.halo = halo
            return halo
        }

        @MainActor
        func setErrorPortRevealed(_ revealed: Bool, style: LayerTreeStyle) {
            guard let node, node.type.hasErrorPort, node.outputPorts[.error] == nil else {
                ghostErrorPort?.isHidden = true
                return
            }
            if revealed, ghostErrorPort == nil {
                let center = CGPoint(x: bounds.width - CanvasGeometry.errorPortInset, y: bounds.height)
                let port = PortLayer(port: .error, center: center, label: FlowEngine.Port.error.rawValue)
                port.apply(style: style)
                if isDetailed {
                    port.attachLabel()
                    if textScale > 0 {
                        port.label?.contentsScale = textScale
                    }
                }
                addSublayer(port)
                ghostErrorPort = port
            }
            ghostErrorPort?.isHidden = !revealed
        }

        /// The small duration label on the subtitle line (DESIGN §9).
        @MainActor
        func setDuration(_ text: String?, style: LayerTreeStyle) {
            guard let text else {
                durationLabel?.isHidden = true
                subtitleText.frame = subtitleFrame(withDuration: false)
                return
            }
            let label: CATextLayer
            if let durationLabel {
                label = durationLabel
            } else {
                label = CATextLayer()
                let subtitle = subtitleFrame(withDuration: true)
                label.frame = CGRect(
                    x: subtitle.maxX + NodeMetrics.gap, y: subtitle.minY + 1,
                    width: NodeMetrics.durationWidth, height: NodeMetrics.subtitleLineHeight
                )
                configure(label, text: text, font: NodeFonts.duration, truncation: .none)
                label.alignmentMode = .right
                label.foregroundColor = style.textSecondary
                if textScale > 0 {
                    label.contentsScale = textScale
                }
                addSublayer(label)
                durationLabel = label
            }
            label.string = text
            label.isHidden = !isDetailed
            subtitleText.frame = subtitleFrame(withDuration: true)
        }

        /// `running` pulses 1 s (DESIGN §3; node.css `node-pulse`); Reduce Motion keeps it static.
        @MainActor
        func setPulsing(_ pulsing: Bool, style: LayerTreeStyle) {
            guard pulsing else {
                pulse?.removeAllAnimations()
                pulse?.isHidden = true
                return
            }
            let layer: CALayer
            if let pulse {
                layer = pulse
            } else {
                layer = CALayer()
                let size = NodeMetrics.badgeSize + 2 * NodeMetrics.pulseSpread
                layer.bounds = CGRect(x: 0, y: 0, width: size, height: size)
                layer.position = CGPoint(x: badge.frame.midX, y: badge.frame.midY)
                layer.cornerRadius = size / 2
                insertSublayer(layer, below: badge)
                pulse = layer
            }
            layer.backgroundColor = style.accentSoft
            layer.isHidden = false
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            let animation = CABasicAnimation(keyPath: "transform.scale")
            animation.fromValue = NodeMetrics.badgeSize / (NodeMetrics.badgeSize + 2 * NodeMetrics.pulseSpread)
            animation.toValue = 1
            animation.duration = 0.5
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            layer.add(animation, forKey: "pulse")
        }

        /// Scales one port 1.3× with the accent ring (hover, drag source, nearest valid target) or marks it a
        /// candidate (accent ring, `accentSoft` fill) during a connection drag (DESIGN §3, §5).
        @MainActor
        func setPortEmphasis(_ emphasis: [CanvasPortKey: PortEmphasis], style: LayerTreeStyle) {
            for port in ports + [ghostErrorPort].compactMap(\.self) {
                port.setEmphasis(emphasis[port.key] ?? .none, style: style)
            }
        }
    }
#endif
