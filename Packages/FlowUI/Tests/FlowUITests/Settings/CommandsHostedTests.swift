// CommandsHostedTests — Settings › Commands hosted offscreen as in `SectionGridHarness`: the pane draws its loaded,
// empty and bridge-missing states, a selected row's detail with a Test run result, and the guide, without a runtime.

#if canImport(AppKit) && DEBUG
    import AppKit
    import FlowEngine
    import FlowServices
    @testable import FlowUI
    import Foundation
    import SwiftUI
    import Testing

    /// Part of the serialized hosted suite (one global probe; views shared across sections).
    extension SectionGridInvalidationTests {
        @MainActor
        private func host(_ model: CommandsModel) async -> CGSize {
            let host = NSHostingView(rootView: AnyView(CommandsContent(model: model)))
            let size = CGSize(width: 760, height: 720)
            let window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
            await HostedSettle.wait(host: host, window: window)
            let fitting = host.fittingSize
            window.contentView = nil
            window.close()
            return fitting
        }

        @Test("Commands: the loaded, empty and bridge-missing states and the guide draw")
        func hostedCommandsPaneStates() async {
            let loaded = CommandsPreview.model()
            await loaded.refresh()
            #expect(loaded.commands.count == 4)
            #expect(await host(loaded).height > 0)

            let empty = CommandsPreview.model(empty: true)
            await empty.refresh()
            #expect(empty.isEmpty)
            #expect(await host(empty).height > 0)

            let missing = CommandsModel(
                service: PreviewCommandsService(snapshot: .unavailable),
                authenticate: { _ in false }, canAuthenticate: { false }
            )
            await missing.refresh()
            #expect(!missing.isAvailable)
            #expect(await host(missing).height > 0)

            loaded.showingGuide = true
            #expect(await host(loaded).height > 0)
        }

        @Test("Commands: a selected row shows its detail and the last Test run")
        func hostedCommandsDetailAndTestRun() async {
            let model = CommandsPreview.model()
            await model.refresh()
            await model.perform(.testRun, on: "hello")
            #expect(model.selectedSlug == "hello")
            #expect(model.testResults["hello"] != nil)
            model.otherFilesExpanded = true
            #expect(await host(model).height > 0)
        }
    }
#endif
