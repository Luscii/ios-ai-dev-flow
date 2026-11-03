---
name: adding-view
description: Project conventions for adding or modifying SwiftUI views in Tepuy — file placement, DesignKit components, button styles, animation tokens, empty states, localization, data access, and service boundaries. Use when the user says "add a screen/page/tab", "build the UI for X", "add a button/row/card/section/picker", "show X in the list", "tweak the layout", "redesign this screen", "add an empty state", or any request that ends in writing or editing SwiftUI in a *Kit package.
---

# Adding or Modifying a View

## Where it goes

Views live under `Features/<FeatureName>/` in the owning Kit, grouped by role: `List/`, `Details/`, `Editor/`, `FormFields/`, `Components/`, `Filters/`. See `package-folder-structure` skill. Reusable cross-feature views go in `DesignKit` (generic) or `SharedViewKit` (domain-aware).

## Non-negotiables

1. **No hardcoded user-facing strings** — always `Strings.…` from LocalizationKit (see `localization` skill; run `regen-strings` after adding keys).
2. **Keep views thin** — views bind, render, and present. Move business logic, reusable calculations, destructive flows, import/export, sync orchestration, cross-model reconciliation, and multi-service action sequencing into services, coordinators, or presentation stores with focused tests.
3. **Reads** via `@Query` directly in views; **mutations** only through services — never write model properties from a view (breaks sync, see `sync` skill). A read a `@Query` can't do goes through a finder: only services call `LocalDataStore`.
4. **Views are `@MainActor`** implicitly; heavy work goes through services via `Task { await … }` — never block the body.
5. Navigation/sheets follow the enum-driven pattern — see `adding-navigation` skill. Always `.sheet(item:)`, never `isPresented:`.
6. Add a `#Preview` for components (see `adding-preview` skill) — skip full screens, editors, detent sheets.
7. **Live-read models** — a `@Query` array or held `@Model` can be invalidated by a sync merge mid-render. Read to-one relationships via `liveX`, to-many via `xUnwrapped`, a singleton `@Query` as `query.liveFirst?.attr ?? default`, and iterate model arrays in a `ForEach` via `.liveIdentified` / `.liveIndexed` (never `id: \.id`). Guard a model held across an async UI gap with `isLive` / `.live` at the action choke point. Read the `swiftdata-models` skill for the full rules.

## DesignKit vocabulary (use these, don't reinvent)

- **Empty states**: `EmptyStateView` — never `ContentUnavailableView` directly. Inside `.overlay {}` + `.background(Color(.systemGroupedBackground))` + `.emptyStateTransition(value:)`. Search no-results: `EmptyStateView.search(text:)`. Pass bare `Button`s in the trailing closure — no style/controlSize at call site.
- **Buttons**: primary/CTA `.buttonStyle(.glassProminent)` + `.controlSize(.large)`; destructive adds `.tint(DesignColors.errorDestructive)`; secondary circular `.buttonStyle(.glass)` + `.buttonBorderShape(.circle)`. Never `.borderedProminent`.
- **Form sheets**: `EditorToolbar` (dismiss + save with validation), fields via `NumericInputField`, `LargeStepperInput`, `PickerFormField`, `TextListFormField`.
- **Other**: `BadgeView`, `DismissibleCard`, `CardGroupBoxStyle` (radius 26), `DismissButton`/`MinimizeButton`.
- **Layout**: `.sizeClassHorizontalContentMargins()` / `.sizeClassHorizontalPadding()` for responsive margins; `.scaledFrame(height:)` for dynamic-type-aware frames.
- **Charts**: a chart's own text (axes, legend, labels on the plot) stays at most the default size with `.chartDynamicTypeSize()`, so it doesn't crowd the plot, and the card built around it (headline, records, tiles) stops growing past XXL with `.chartCardDynamicTypeSize()`, so it stays on screen with its controls. The rest of the screen keeps growing.

## Animation

Only `DesignAnimation` tokens — never inline curves/durations:

| Token | Use for |
|---|---|
| `.micro` | stepper taps, small increments |
| `.default` | toggles, panel show/hide, selection |
| `.spring` | list add/remove/reorder |
| `.content` | empty-state fades, list transitions |
| `.progress` | linear progress bars and timers |

Always gate on `@Environment(\.accessibilityReduceMotion)`: `reduceMotion ? nil : DesignAnimation.default`. Numeric text: `.contentTransition(.numericText())`.

## Definition of done

- [ ] Strings localized in **all 8 locales** (de, en, en-GB, es, fr, it, nl, pt-PT)
- [ ] Dark mode + at least one large Dynamic Type size checked (see `validate-ui` skill)
- [ ] Reduce Motion respected for any new animation
- [ ] `#Preview` added for new components
- [ ] Nontrivial workflows live behind services/stores with focused tests
- [ ] Builds clean via `./Scripts/build.sh`
