import FlowEngine
import FlowUI
import Testing

@MainActor
@Suite("Autocomplete model")
struct AutocompleteModelTests {
    let model = AutocompleteModel(context: TemplateFixtures.context)

    /// Updates the model with the caret at the end of `text`.
    private func type(_ text: String) {
        model.update(text: text, caret: text.utf16.count)
    }

    private func labels() -> [String] {
        model.items.map(\.label)
    }

    @Test func closedOutsideAnExpression() {
        type("Hello")
        #expect(!model.isOpen)
        type("{{ now }} after")
        #expect(!model.isOpen)
    }

    @Test func rootsInDesignOrder() {
        type("{{")
        #expect(model.isOpen)
        #expect(model.mode == .path)
        #expect(model.base == nil)
        #expect(labels() == [
            "trigger", "build", "save_row", "readings", "lamps", "weather", "desk_lamp",
            "flow", "now", "env", "credentials",
        ])
        #expect(model.headerTitle == "Context — upstream first")
    }

    @Test func rootRowsCarryDetailsValuesAndBadges() throws {
        type("{{ ")
        let trigger = try #require(model.items.first)
        #expect(trigger.detail == "alias for desk_lamp")
        #expect(trigger.typeBadge == "object")
        #expect(trigger.isDrillable)
        #expect((trigger.valuePreview?.count ?? 0) <= TemplateValueText.previewLimit)

        let build = try #require(model.items.first { $0.label == "build" })
        #expect(build.detail == "Build message")
        #expect(build.typeBadge == AutocompleteModel.declaredBadge)
        #expect(build.isDeclared)

        let now = try #require(model.items.first { $0.label == "now" })
        #expect(now.valuePreview == #""2026-09-30T18:40:00Z""#)
        #expect(now.typeBadge == "string")
        #expect(!now.isDrillable)
    }

    @Test func fuzzyFilterByTypedPrefix() {
        type("{{ we")
        #expect(labels().first == "weather")
        type("{{ zzz")
        #expect(model.isOpen)
        #expect(model.items.isEmpty)
        #expect(model.emptyMessage == AutocompleteModel.noMatches)
    }

    @Test func drillInWithArrowOrDot() {
        type("{{ ")
        model.moveSelection(by: 5) // weather
        #expect(model.selectedItem?.label == "weather")
        let edit = model.drillIn()
        #expect(edit?.replacement == "{{ weather.")
        #expect(model.base?.text == "weather")
        #expect(labels() == ["body", "status"])
        #expect(model.headerTitle == "weather")

        let dot = model.handleDot()
        #expect(dot?.replacement == "{{ weather.body.")
        #expect(labels() == ["content-type", "main", "weather"])
    }

    @Test func arrowNavigationSurvivesDrillingIn() {
        type("{{ ")
        let roots = labels()
        model.moveSelection(by: 5) // weather: drillable
        #expect(model.selectedItem?.label == "weather")
        let drilled = model.drillIn()
        #expect(drilled != nil)
        let children = labels()
        #expect(children.count >= 2)
        #expect(model.isOpen)
        #expect(model.selectedIndex == 0)
        model.moveSelection(by: 1)
        #expect(model.selectedItem?.label == children[1])
        let parent = model.back()
        #expect(parent?.replacement == "{{ ")
        #expect(labels() == roots)
    }

    @Test func dotIsTypedWhenTheSelectionIsALeaf() {
        type("{{ now")
        #expect(model.selectedItem?.label == "now")
        #expect(model.handleDot() == nil)
    }

    @Test func arraysListIndexesFromTheSample() {
        type("{{ lamps.body.devices.")
        #expect(labels() == ["[0]", "[1]", "[2]"])
        #expect(model.items[0].typeBadge == "object")
        let accept = model.accept()
        #expect(accept?.replacement == "{{ lamps.body.devices[0] }}")
    }

    @Test func bracketTermsFilterIndexes() {
        type("{{ lamps.body.devices[1")
        #expect(labels() == ["[1]"])
    }

    @Test func oddKeysAreBracketed() throws {
        type("{{ weather.body.con")
        let item = try #require(model.items.first)
        #expect(item.label == "content-type")
        #expect(item.step == #"["content-type"]"#)
        #expect(model.accept()?.replacement == #"{{ weather.body["content-type"] }}"#)
    }

    @Test func backReturnsToTheParent() {
        type("{{ weather.body.")
        let edit = model.back()
        #expect(edit?.replacement == "{{ weather.")
        #expect(model.base?.text == "weather")
        let root = model.back()
        #expect(root?.replacement == "{{ ")
        #expect(model.base == nil)
        #expect(model.back() == nil)
    }

    @Test func acceptAddsClosingBracesWhenMissing() {
        let text = "Temp {{ weather.body.main.te"
        type(text)
        let edit = model.accept()
        #expect(edit?.replacement == "{{ weather.body.main.temp }}")
        #expect(edit.map { $0.applied(to: text) } == "Temp {{ weather.body.main.temp }}")
        #expect(edit?.caret == "Temp {{ weather.body.main.temp }}".utf16.count)
        #expect(!model.isOpen)
    }

    @Test func acceptReusesExistingClosingBraces() {
        let text = "{{ tri}} tail"
        model.update(text: text, caret: 6)
        let edit = model.accept()
        #expect(edit.map { $0.applied(to: text) } == "{{ trigger }} tail")
        #expect(edit?.caret == "{{ trigger }}".utf16.count)
    }

    @Test func acceptLeavesALaterCloseAlone() {
        let text = "{{ tri | upper }}"
        model.update(text: text, caret: 6)
        let edit = model.accept()
        #expect(edit.map { $0.applied(to: text) } == "{{ trigger | upper }}")
        #expect(edit?.caret == "{{ trigger".utf16.count)
    }

    @Test func pathsAfterAnOperatorReplaceOnlyTheToken() {
        let text = "{{ trigger.value > rea"
        type(text)
        #expect(model.base == nil)
        #expect(labels().first == "readings")
        let edit = model.accept()
        #expect(edit.map { $0.applied(to: text) } == "{{ trigger.value > readings }}")
    }

    @Test func pipeListsFiltersWithSignatures() throws {
        type("{{ trigger.value | ")
        #expect(model.mode == .filter)
        #expect(model.headerTitle == "Filters")
        #expect(labels() == Template.filterSignatures.map(\.name))
        let round = try #require(model.items.first { $0.label == "round" })
        #expect(round.valuePreview == "round[: arg]")
        #expect(round.detail == "number to number, half away from zero")
        #expect(model.items.first { $0.label == "default" }?.valuePreview == "default: arg")
        #expect(model.items.first { $0.label == "upper" }?.valuePreview == "upper")
    }

    @Test func filterAcceptInsertsTheSignatureInsertion() {
        let text = "{{ trigger.state | up"
        type(text)
        #expect(labels().first == "upper")
        let edit = model.accept()
        #expect(edit.map { $0.applied(to: text) } == "{{ trigger.state | upper }}")
    }

    @Test func filterWithARequiredArgumentKeepsTheCaretBeforeTheClose() {
        let text = "{{ trigger.state | def"
        type(text)
        let edit = model.accept()
        let result = edit.map { $0.applied(to: text) }
        #expect(result == "{{ trigger.state | default:  }}")
        #expect(edit?.caret == "{{ trigger.state | default: ".utf16.count)
    }

    @Test func orIsNotAFilterPipe() {
        type("{{ trigger.value || now")
        #expect(model.mode == .path)
        #expect(labels().first == "now")
        type("{{ | ")
        #expect(!model.isOpen)
        type("{{ trigger | round: 1")
        #expect(!model.isOpen)
    }

    @Test func declaredShapeFallbackIsLabelled() {
        type("{{ save_row.")
        #expect(model.isShowingDeclaredShape)
        #expect(labels() == ["inserted_at", "row_id", "table"])
        #expect(model.items.allSatisfy { $0.typeBadge == AutocompleteModel.declaredBadge })
        #expect(model.items.first { $0.label == "row_id" }?.valuePreview == "number")

        type("{{ weather.")
        #expect(!model.isShowingDeclaredShape)
    }

    @Test func anyLeafAdmitsTypedSubPaths() {
        type("{{ build.")
        #expect(model.isShowingDeclaredShape)
        #expect(model.items.isEmpty)
        #expect(model.emptyMessage == AutocompleteModel.anyPathHint)

        let text = "{{ build.message"
        type(text)
        #expect(labels() == ["message"])
        #expect(model.items[0].kind == .typed)
        #expect(model.items[0].isDrillable)
        #expect(model.accept().map { $0.applied(to: text) } == "{{ build.message }}")

        type("{{ build.list[2")
        #expect(model.items.first?.step == "[2]")
    }

    @Test func credentialRowsNeverShowValues() {
        type("{{ credentials.")
        #expect(labels() == ["openweather_key", "sheets_token"])
        #expect(model.items.allSatisfy { $0.valuePreview == TemplateContext.credentialPlaceholder })
    }

    @Test func selectionWrapsAndClampsOnUpdate() {
        type("{{ ")
        model.moveSelection(by: -1)
        #expect(model.selectedItem?.label == "credentials")
        model.moveSelection(by: 1)
        #expect(model.selectedIndex == 0)
        model.select(index: 3)
        #expect(model.selectedIndex == 3)
        model.select(index: 99)
        #expect(model.selectedIndex == 3)
        type("{{ n")
        #expect(model.selectedIndex == 0)
    }

    @Test func clickAcceptsTheRow() {
        let text = "{{ "
        type(text)
        let edit = model.accept(at: 8) // now
        #expect(edit.map { $0.applied(to: text) } == "{{ now }}")
        #expect(model.accept(at: 0) == nil) // closed
    }

    @Test func closeResets() {
        type("{{ weather.")
        model.close()
        #expect(!model.isOpen)
        #expect(model.items.isEmpty)
        #expect(model.base == nil)
        #expect(model.drillIn() == nil)
    }

    @Test func numbersDoNotOpenTheList() {
        type("{{ 3")
        #expect(!model.isOpen)
    }

    @Test func scalarsHaveNoChildren() {
        type("{{ trigger.value.")
        #expect(model.isOpen)
        #expect(model.items.isEmpty)
        type("{{ nobody.")
        #expect(model.items.isEmpty)
    }
}
