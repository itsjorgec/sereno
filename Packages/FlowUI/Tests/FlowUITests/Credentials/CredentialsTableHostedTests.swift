// CredentialsTableHostedTests — the Credentials table on `SectionGrid` (D-106), hosted offscreen as in
// `SectionGridHarness`: it draws its rows, a selection redraws the rows whose selection changed, opening a usage
// popover redraws no row, and the empty state replaces the rows. Secrets are the placeholder "example".

#if canImport(AppKit) && DEBUG
    import AppKit
    import FlowServices
    import FlowStore
    @testable import FlowUI
    import Foundation
    import SwiftUI
    import Testing

    /// Part of the serialized section-grid suite: both count bodies through the one global `SectionGridProbe`.
    extension SectionGridInvalidationTests {
        @MainActor
        private final class Hosted {
            let model: CredentialsModel
            let window: NSWindow
            let host: NSHostingView<AnyView>

            init(model: CredentialsModel) {
                self.model = model
                host = NSHostingView(rootView: AnyView(
                    CredentialsContentView(model: model, now: Date(), onOpenUse: { _ in }, announce: { _ in })
                ))
                let size = CGSize(width: 900, height: 500)
                window = NSWindow(
                    contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                    backing: .buffered, defer: false
                )
                window.isReleasedWhenClosed = false
                window.contentView = host
                host.frame = CGRect(origin: .zero, size: size)
            }

            /// Suspends rather than spinning the run loop (as `SectionGridHarness.settle`).
            func settle() async {
                for _ in 0 ..< 4 {
                    try? await Task.sleep(for: .milliseconds(20))
                    host.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                }
            }

            func count(_ action: () -> Void) async -> Int {
                await settle()
                SectionGridProbe.reset()
                action()
                await settle()
                return SectionGridProbe.rows
            }

            func close() {
                window.contentView = nil
                window.close()
            }
        }

        private func credentialsModel(names: [String]) async throws -> CredentialsModel {
            let database = try AppDatabase.inMemory()
            let model = CredentialsModel(
                secretStore: InMemorySecretStore(), repository: CredentialRepository(database: database)
            )
            for name in names {
                await model.create(name: name, kind: .apiKey, secret: "example", note: nil)
            }
            await model.refresh()
            return model
        }

        @Test("Credentials: rows draw; a selection redraws the rows it changes; a usage popover redraws none")
        func credentialsRowsAndSelection() async throws {
            let model = try await credentialsModel(names: ["alpha", "beta", "gamma"])
            SectionGridProbe.reset()
            let hosted = Hosted(model: model)
            defer { hosted.close() }
            await hosted.settle()
            #expect(SectionGridProbe.rows >= 3, "three credentials drew: \(SectionGridProbe.rows)")
            let selected = await hosted.count { model.selectedName = "beta" }
            #expect(selected == 1, "\(selected)")
            let moved = await hosted.count { model.selectedName = "gamma" }
            #expect(moved >= 1 && moved <= 2, "\(moved)")
            let popover = await hosted.count { model.usagePopoverName = "alpha" }
            #expect(popover == 0, "\(popover)")
        }

        @Test("Credentials: a sort from the header binding reorders without redrawing a row")
        func credentialsSort() async throws {
            let model = try await credentialsModel(names: ["alpha", "beta", "gamma"])
            let hosted = Hosted(model: model)
            defer { hosted.close() }
            let redrawn = await hosted.count { model.sort = CredentialSort(column: .name, ascending: false) }
            #expect(redrawn == 0, "\(redrawn)")
            #expect(model.visibleItems.map(\.name) == ["gamma", "beta", "alpha"])
        }

        @Test("Credentials: no credentials, the empty state, no rows")
        func credentialsEmpty() async throws {
            let model = try await credentialsModel(names: [])
            SectionGridProbe.reset()
            let hosted = Hosted(model: model)
            defer { hosted.close() }
            await hosted.settle()
            #expect(model.isLoaded)
            #expect(SectionGridProbe.rows == 0)
            #expect(SectionGridProbe.grids > 0, "the grid (header and overlay) drew")
        }
    }
#endif
