import FlowEngine
import FlowUI
import Testing

@Suite("Template context")
struct TemplateContextTests {
    let context = TemplateFixtures.context

    @Test func upstreamIsNearestFirst() {
        #expect(context.upstreamOrder == ["build", "save_row", "readings", "lamps", "weather", "desk_lamp"])
        #expect(context.scope.upstream == Set(context.upstreamOrder))
        #expect(context.scope.otherSlugs.contains("lamp_off"))
        #expect(!context.scope.upstream.contains("check"))
    }

    @Test func upstreamOrderBreaksTiesByEdgeOrder() {
        // Diamond: a → b, a → c, b → d, c → d. From d: b and c (distance 1, edge order), then a.
        let flow = Flow(
            slug: "diamond",
            name: "Diamond",
            actions: [
                Action(slug: "a", type: .webhook, name: "A"),
                Action(slug: "b", type: .transform, name: "B"),
                Action(slug: "c", type: .transform, name: "C"),
                Action(slug: "d", type: .notify, name: "D"),
            ],
            edges: [
                Edge(from: "a", to: "b"), Edge(from: "a", to: "c"),
                Edge(from: "c", to: "d"), Edge(from: "b", to: "d"),
            ]
        )
        let context = TemplateContext.make(flow: flow, action: "d", samples: [:], credentialNames: [])
        #expect(context.upstreamOrder == ["c", "b", "a"])
        #expect(context.triggerSlug == "a")
        #expect(context.rootOrder == ["trigger", "c", "b", "a", "flow", "now", "env", "credentials"])
    }

    @Test func triggerAliasesTheTriggerSample() {
        #expect(context.triggerSlug == "desk_lamp")
        #expect(context.samples["trigger"] == TemplateFixtures.samples["desk_lamp"])
        #expect(context.declaredShapes["trigger"] == ActionConfigs.declaredOutputShape(for: .deviceEvent))
    }

    @Test func credentialsAreAlwaysPlaceholders() {
        let leaked = TemplateContext.make(
            flow: TemplateFixtures.flow,
            action: TemplateFixtures.editingAction,
            samples: ["credentials": ["openweather_key": "sk-live-secret"]],
            credentialNames: ["openweather_key"]
        )
        #expect(leaked.samples["credentials"] == ["openweather_key": "•••"])
        #expect(!leaked.samples.description.contains("sk-live-secret"))
    }

    @Test func resolvePrefersSamplesThenDeclaredShapes() throws {
        let temp = try context.resolve(#require(TemplatePath.parse("weather.body.main.temp")))
        #expect(temp.value == 18.44)
        #expect(!temp.isDeclared)

        let row = try context.resolve(#require(TemplatePath.parse("save_row.row_id")))
        #expect(row.value == "number")
        #expect(row.isDeclared)

        let anything = try context.resolve(#require(TemplatePath.parse("build.whatever[3].deep")))
        #expect(anything.value == "any")
        #expect(anything.isDeclared)

        let missing = try context.resolve(#require(TemplatePath.parse("weather.body.nope")))
        #expect(missing.value == nil)
        #expect(!missing.isDeclared)

        let unknownRoot = context.resolve(TemplatePath(root: "nobody"))
        #expect(unknownRoot.value == nil)
    }

    @Test func declaredArraysDescribeEveryElement() {
        let shape: JSONValue = ["rules": [["passed": "boolean"]]]
        let context = TemplateContext(scope: TemplateScope(upstream: ["check"]), declaredShapes: ["check": shape])
        let passed = context.resolve(TemplatePath(root: "check", keys: [.key("rules"), .index(7), .key("passed")]))
        #expect(passed.value == "boolean")
        #expect(passed.isDeclared)
    }

    @Test func scopeShapesDriveUnknownPathChecks() {
        #expect(context.scope.shapes["weather"] == TemplateFixtures.samples["weather"])
        #expect(context.scope.shapes["save_row"] == ActionConfigs.declaredOutputShape(for: .store))
        #expect(context.scope.shapes["lamp_off"] == nil)
    }
}

@Suite("Template path")
struct TemplatePathTests {
    @Test func parsesAndPrintsStaticPaths() throws {
        let path = try #require(TemplatePath.parse(#"weather.body["content-type"]"#))
        #expect(path.root == "weather")
        #expect(path.keys == [.key("body"), .key("content-type")])
        #expect(path.text == #"weather.body["content-type"]"#)

        let indexed = try #require(TemplatePath.parse("lamps.body.devices[1].name"))
        #expect(indexed.keys == [.key("body"), .key("devices"), .index(1), .key("name")])
        #expect(indexed.text == "lamps.body.devices[1].name")
        #expect(TemplatePath.parse("a['b\\'c']")?.keys == [.key("b'c")])
    }

    @Test func rejectsNonStaticText() {
        for text in ["", "1a", "a.", "a[i]", "a b", "a[0", "a | upper", "a.[0]", #"a["x"#] {
            #expect(TemplatePath.parse(text) == nil, "\(text)")
        }
    }

    @Test func keywordsAndOddKeysUseBrackets() {
        #expect(TemplatePath.step(.key("true")) == #"["true"]"#)
        #expect(TemplatePath.step(.key("a b")) == #"["a b"]"#)
        #expect(TemplatePath.step(.key(#"q"t"#)) == #"["q\"t"]"#)
        #expect(TemplatePath.step(.index(2)) == "[2]")
    }
}

@Suite("Fuzzy match")
struct FuzzyMatchTests {
    @Test func subsequenceScoring() {
        #expect(FuzzyMatch.score("", "anything") == 0)
        #expect(FuzzyMatch.score("xyz", "weather") == nil)
        let prefix = FuzzyMatch.score("we", "weather") ?? 0
        let scattered = FuzzyMatch.score("we", "low_energy") ?? 0
        #expect(prefix > scattered)
        #expect(FuzzyMatch.matchedOffsets("wth", "weather") == [0, 3, 4])
    }

    @Test func rankKeepsOrderForEqualScores() {
        let ranked = FuzzyMatch.rank(["lamps", "lamp_off", "weather"], by: "lam") { $0 }
        #expect(ranked == ["lamps", "lamp_off"])
        #expect(FuzzyMatch.rank(["b", "a"], by: "") { $0 } == ["b", "a"])
    }
}
