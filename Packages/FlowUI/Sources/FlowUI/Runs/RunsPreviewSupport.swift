// RunsPreviewSupport — fixture runs over the shell's preview Flow for the runs drawer's #Previews.

import FlowEngine
import Foundation

@MainActor
enum RunsPreview {
    /// A model with the preview Flow open and four runs: failed (selected), succeeded, "Run from", running.
    static func make() -> (app: AppModel, runs: RunsModel) {
        let app = ShellPreview.model()
        let flow = ShellPreview.flow
        app.flows = [flow]
        app.open(flow.id)
        let runs = RunsModel(app: app)
        let now = Date()
        var rows: [RunRow] = []
        var executions: [RunID: [ActionExecution]] = [:]
        func add(_ status: RunStatus, minutesAgo: Double, event: JSONValue, failing: Bool) {
            let started = now.addingTimeInterval(-minutesAgo * 60)
            let run = Run(
                flowID: flow.id, flowVersion: 1, triggerActionID: flow.action("motion")?.id, status: status,
                startedAt: started, finishedAt: status == .running ? nil : started.addingTimeInterval(0.42),
                error: failing ? RunError(code: "device_unreachable", message: "Porch lamp did not respond.") : nil
            )
            let list = sample(run: run, flow: flow, event: event, failing: failing, live: status == .running)
            rows.append(RunRow(run: run, executions: list))
            executions[run.id] = list
        }
        add(.failed, minutesAgo: 3, event: ["value": true], failing: true)
        add(.succeeded, minutesAgo: 60 * 26, event: ["value": true], failing: false)
        add(.succeeded, minutesAgo: 60 * 24 * 9, event: ["value": true, "run_from": "check"], failing: false)
        add(.running, minutesAgo: 0.1, event: ["synthetic": true], failing: false)
        runs.seed(rows, executions: executions, selecting: rows.first?.id)
        return (app, runs)
    }

    /// `motion → check → lamp` executions for one run.
    private static func sample(
        run: Run, flow: Flow, event: JSONValue, failing: Bool, live: Bool
    ) -> [ActionExecution] {
        guard let motion = flow.action("motion"), let check = flow.action("check"), let lamp = flow.action("lamp")
        else { return [] }
        let start = run.startedAt
        let trigger = ActionExecution(
            runID: run.id, actionID: motion.id, actionSlug: motion.slug, actionType: motion.type,
            status: .succeeded, input: event, output: event, startedAt: start, finishedAt: start
        )
        let verdict: JSONValue = ["value": true, "passed": true]
        let condition = ActionExecution(
            runID: run.id, actionID: check.id, actionSlug: check.slug, actionType: check.type,
            parentExecutionID: trigger.id, port: .default, status: live ? .running : .succeeded,
            input: event, output: live ? nil : verdict, startedAt: start.addingTimeInterval(0.01),
            finishedAt: live ? nil : start.addingTimeInterval(0.02)
        )
        guard !live else { return [trigger, condition] }
        let action = ActionExecution(
            runID: run.id, actionID: lamp.id, actionSlug: lamp.slug, actionType: lamp.type,
            parentExecutionID: condition.id, port: .true, status: failing ? .failed : .succeeded,
            input: verdict, output: failing ? nil : ["on": true, "confirmed_by": "notification"],
            error: failing ? RunError(code: "device_unreachable", message: "Porch lamp did not respond.") : nil,
            startedAt: start.addingTimeInterval(0.02), finishedAt: start.addingTimeInterval(0.42)
        )
        return [trigger, condition, action]
    }
}
