// Flow+Homes — what a Flow names that belongs to a home or must be unique across homes (ADR 0041 §3, §4, §10).

public extension Flow {
    /// One concrete device id a Flow's action names: a `device_id` string or a `device_ids[]` element (the fields
    /// `FlowExporter` turns into device refs). `"any"`, an empty string and a `{{ … }}` template name no device.
    struct DeviceUse: Sendable, Hashable {
        /// The action naming the device.
        public var action: Slug
        /// `device_id` or `device_ids`.
        public var field: String
        /// The device id as stored.
        public var deviceID: String

        public init(action: Slug, field: String, deviceID: String) {
            self.action = action
            self.field = field
            self.deviceID = deviceID
        }
    }

    /// Every concrete device id the Flow's actions name, in action order, `device_id` before `device_ids[]`, each
    /// id once per field. What the home assignment counts (ADR 0041 §10 rule 1) and what `device_in_other_home`
    /// checks (§4).
    var deviceUses: [DeviceUse] {
        actions.flatMap { action -> [DeviceUse] in
            var uses: [DeviceUse] = []
            if let id = action.config["device_id"]?.stringValue, Self.isConcreteDeviceID(id) {
                uses.append(DeviceUse(action: action.slug, field: "device_id", deviceID: id))
            }
            var seen: Set<String> = []
            for element in action.config["device_ids"]?.arrayValue ?? [] {
                guard let id = element.stringValue, Self.isConcreteDeviceID(id), seen.insert(id).inserted else {
                    continue
                }
                uses.append(DeviceUse(action: action.slug, field: "device_ids", deviceID: id))
            }
            return uses
        }
    }

    /// The `path` of every Webhook trigger in the Flow, enabled or not, in action order; empty paths left out.
    /// Paths are unique across every home's Flows (ADR 0041 §3).
    var webhookPaths: [String] {
        actions.compactMap { action in
            guard action.type == .webhook, let path = action.config["path"]?.stringValue, !path.isEmpty else {
                return nil
            }
            return path
        }
    }

    private static func isConcreteDeviceID(_ id: String) -> Bool {
        !id.isEmpty && id != DeviceEventConfig.anyDevice && !Template.containsExpression(id)
    }
}
