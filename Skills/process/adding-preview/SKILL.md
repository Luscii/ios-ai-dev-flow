---
name: adding-preview
description: 'Use when adding a #Preview to any SwiftUI view in this project, when previewing a row/card/form-field/chart/control that reads from SwiftData, when wiring sample data into a preview, or when a preview fails with "Cannot use @Query" / shows EmptyView / hits `__designTimeSelection` ambiguity.'
---

# Adding a SwiftUI Preview

Previews use `#Preview` (not `PreviewProvider`).

When `.dev/skills/adding-preview.md` exists, read it too: the project's own additions to this skill, such as the Module accessors that are safe in a preview, and how a preview reads a model that syncs.

## What to preview, what to skip

**Preview components, not screens.** A preview should target a reusable building block — a row, a card, a badge, a control, a form field, a chart, a contained list. When a screen *contains* something worth seeing, preview the contained piece directly — don't preview the whole screen with its toolbar/sheet/navigation wiring.

**Avoid previews that require complex service wiring.** Mocks for one- or two-method protocols (formatters, finders, lightweight providers) are fine. Mocks that have to satisfy 5+ method protocols, store/analytics/sync controllers, or full module facades are not — drop the preview instead.

| Preview these | Skip these |
|---|---|
| Rows (`*RowView`) | Lists (`*ListView`, `*SelectionView`) |
| Cards | Editors, admin screens, full-screen forms |
| Form fields (`*FormField`) | Their linked picker/editor screens |
| Inputs and controls (steppers, spinners, timers) | Filter sheets (`*FilterView` with `presentationDetents`) |
| Badges, indicators, labels, connectors | Settings panels, About/Support screens |
| Metadata views | Onboarding flows |
| Charts, heatmaps, badges | Detail screens (`*DetailsView` with toolbar/title) |
| Contained lists / page-views as a building block | `*DestinationContent`, `*SheetContent` routing types |
| Section and step views (rendered in a list) | Root containers (`RootView` and its tab or split roots) |

## Shape 1 — Pure props

Use when the view is fully driven by init parameters / `Binding`s. `@Previewable @State` for mutable bindings.

```swift
#Preview {
  @Previewable @State var isOn = true
  Toggle("Archived", isOn: $isOn).padding()
}
```

Wrap form fields in `Form { … }` so they get the real list-row look. Inline controls and rows preview directly with `.padding()`.

## Shape 2 — `ModelContainer`-backed

Use when the view reads from SwiftData (any view with `@Query`).

```swift
internal import ModelKit
internal import ModelPreviewKit
import SwiftData

private struct ItemRowPreviewList: View {
  @Query private var items: [Item]

  var body: some View {
    List(items) { item in
      ItemRowView(item: item)
    }
  }
}

#Preview {
  ModelPreviewWrapper { ItemRowPreviewList() }
}
```

**Why the nested helper?** A manually-constructed `Item(…)` is detached, so relationship and identity behavior won't match a real SwiftData row. Top-level `@Previewable @Query` doesn't get the wrapper's environment either. The nested view receives the environment correctly and pulls real entities.

**Add the dependency once per Kit.** In `<Kit>/Package.swift`:

```swift
dependencies: [
  // …existing…
  .package(path: "../ModelPreviewKit"),
],
targets: [
  .target(
    name: "<Kit>",
    dependencies: [
      // …existing…
      "ModelPreviewKit",
    ],
    …
  ),
],
```

Then re-run `./Scripts/generate.sh`.

**Sample data.** Don't invent entities per preview — extend `ModelPreviewKit/Sources/ModelPreviewKit/SampleData.swift` when a reusable fixture is needed, and insert it in `PreviewContainer.createWithSampleData()`.

## Cross-module navigation previews

No shared preview-navigation package exists right now. If a component contains
`NavigationLink(value: SharedDestination.…)`, either skip the preview or build a
minimal local `NavigationStack` harness that registers a stub
`.navigationDestination(for: SharedDestination.self)`. Keep that harness private
to the preview file unless multiple previews need the same helper.

## Toolbar-button previews

A toolbar button can't render outside a toolbar, so its preview needs a minimal `NavigationStack { Text(…).toolbar { ToolbarItem { … } } }` harness. That's not a full-screen preview — it's the minimum bridging for the component to be visible.

## Multiple variants

Distinct visual states get separate `#Preview("Label")` blocks: `Empty`, `Populated`, `Error`, `Busy`, etc.

```swift
#Preview("Populated") { … }
#Preview("Empty") { … }
```

## Lightweight services are OK

A stateless utility from a Module, such as a formatter, a converter or a finder with one or two methods, is fine to pass to a row, form field or control. The project's notes list the ones it has.

What's **not** fine: creators, updaters and deleters wired to lifecycle, analytics (`AnalyticsKit.Analytics`), error tracking, sync controllers and status providers, stores, or anything that takes a bundle of dependencies. If you'd need to write a `private final class Preview*` stub satisfying more than ~2 methods, that's the signal you're trying to preview a screen — drop the preview.

## Don't write preview-only comments

If a preview can't be added (macro bug, too much wiring, full screen), just omit it. No `// Preview attempted but failed…` notes in source — they're noise that rots fast.

## Known gotcha — `__designTimeSelection` ambiguity

Symptom: `BuildProject` succeeds but `RenderPreview` (or Xcode's canvas) reports:

```
ambiguous use of '__designTimeSelection'
…found this candidate in module 'SwiftUI'
…found this candidate in module 'SwiftUI'
```

Cause: SwiftUI's preview macro adds `__designTimeSelection(…)` instrumentation around every view expression. When a file uses `internal import` of a kit that re-exports SwiftUI, both the `T -> T` and `T: View -> some View` overloads of that helper become visible at the same call site and the compiler can't pick one. Hits `Button { } label: { someView }` patterns most often.

Workaround: preview the underlying lower-level view that doesn't have the `internal import` re-export (preview the DesignKit component itself instead of a feature Kit's wrapper of it). The build is still correct — only the preview thunk fails.

## Verifying

After writing a preview:

1. **Build** via `./Scripts/build.sh` — confirms compilation. SourceKit's "No such module …" warnings on `internal import` lines are noisy false positives in this project; rely on the build, not on SourceKit.
2. **Run `./Scripts/check.sh`** before pushing — SwiftLint will catch issues like superfluous `throws` keywords inside preview mock stubs (one common slip when implementing an `async throws` protocol method as a no-op).
3. **Render** it with Xcode's MCP server (`RenderPreview`), from this worktree's workspace, as the `validate-ui` skill's Previews first describes, and look at the image. Its path is the project-relative one: find the file with `rg --files | rg '/<FileName>\\.swift$'`; package files are typically `<Kit>/Sources/<Kit>/…`, or `Sources/<Package>/…` in a package repository, and an extension's are under its own target's folder.
4. For files with multiple `#Preview` blocks, pick each one with `previewDefinitionIndexInFile`, counting from 0.

A preview is how a UI change is checked first, before any simulator screenshots, so a component a change touches is worth a preview whenever the table above allows one.
