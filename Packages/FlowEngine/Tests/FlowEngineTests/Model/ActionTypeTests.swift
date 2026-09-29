import FlowEngine
import Testing

@Suite("ActionType")
struct ActionTypeTests {
    @Test("Exactly the eleven types of PRD §7.3, in order")
    func theEleven() {
        #expect(ActionType.allCases.count == 11)
        #expect(ActionType.allCases.map(\.rawValue) == [
            "device_event", "schedule", "webhook", "http_request", "device_action",
            "condition", "transform", "delay", "store", "notify", "send_to_flow",
        ])
        #expect(ActionType.allCases.filter(\.isTrigger).count == 3)
    }

    @Test("Categories follow the DESIGN §2.4 mapping")
    func categories() {
        let expected: [ActionType: ActionCategory] = [
            .deviceEvent: .trigger, .schedule: .trigger, .webhook: .trigger,
            .deviceAction: .device,
            .condition: .logic, .delay: .logic, .sendToFlow: .logic,
            .transform: .data, .store: .data,
            .httpRequest: .io, .notify: .io,
        ]
        for type in ActionType.allCases {
            #expect(type.category == expected[type], "\(type.rawValue)")
            #expect(type.isTrigger == (expected[type] == .trigger))
        }
        #expect(ActionCategory.allCases.map(\.rawValue) == ["trigger", "device", "logic", "data", "io"])
    }

    @Test("Condition has true/false ports, everything else default")
    func ports() {
        #expect(Port.allCases.map(\.rawValue) == ["default", "true", "false", "error"])
        for type in ActionType.allCases {
            #expect(type.outputPorts == (type == .condition ? [.true, .false] : [.default]))
        }
    }

    @Test("Triggers have no input and no error port (D-02)")
    func inputAndErrorPorts() {
        for type in ActionType.allCases {
            #expect(type.hasInputPort == !type.isTrigger)
            #expect(type.hasErrorPort == !type.isTrigger)
            #expect(type.accepts(outputPort: .error) == !type.isTrigger)
            for port in type.outputPorts {
                #expect(type.accepts(outputPort: port))
            }
        }
        #expect(!ActionType.condition.accepts(outputPort: .default))
        #expect(!ActionType.delay.accepts(outputPort: .true))
        #expect(ActionType.condition.accepts(outputPort: .false))
    }

    @Test("Labels and one-line descriptions match the mockup fixture")
    func labelsAndDescriptions() {
        #expect(ActionType.allCases.map(\.label) == [
            "Device Event", "Schedule", "Webhook", "HTTP Request", "Device Action",
            "Condition", "Transform", "Delay", "Store", "Notify", "Send to Flow",
        ])
        #expect(ActionType.deviceEvent.summaryDescription
            == "Starts a Run when a device capability changes or meets a condition.")
        #expect(ActionType.sendToFlow.summaryDescription
            == "Runs another Flow with a payload, waiting for its return or not.")
        #expect(ActionType.delay.summaryDescription == "Waits before continuing. Does not survive app restart in MVP.")
        for type in ActionType.allCases {
            #expect(!type.label.isEmpty)
            #expect(type.summaryDescription.hasSuffix("."))
        }
    }

    @Test("Category labels group the tray and the palette")
    func categoryLabels() {
        #expect(ActionCategory.allCases.map(\.label) == ["Triggers", "Devices", "Logic", "Data", "I/O"])
    }
}
