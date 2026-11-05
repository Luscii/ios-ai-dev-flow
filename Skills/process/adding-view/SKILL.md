---
name: adding-view
description: Project conventions for adding or modifying SwiftUI views — file placement, DesignKit components, button styles, animation tokens, empty states, localization, data access, and service boundaries. Use when the developer says "add a screen/page/tab", "build the UI for X", "add a button/row/card/section/picker", "show X in the list", "tweak the layout", "redesign this screen", "add an empty state", or any request that ends in writing or editing SwiftUI in a *Kit package.
---

# Adding or Modifying a View

When `.dev/skills/adding-view.md` exists, read it too: the project's own additions to this skill, such as its DesignKit components and modifiers, its shared navigation Kit, and the rules its synced models add.

## Where it goes

Views live under `Features/<FeatureName>/` in the owning Kit, grouped by role: `List/`, `Details/`, `Editor/`, `FormFields/`, `Components/`, `Filters/`. See `package-folder-structure` skill. A generic building block several features share goes in `DesignKit`; a domain-aware one goes in a shared Kit once two features need it. In a package repository (`./Scripts/config.sh packageAtRoot` prints `true`), the package's own folders under `Sources/<Package>/` play both parts.

## Non-negotiables

1. **No hardcoded user-facing strings** — always `Strings.…` from LocalizationKit (see `localization` skill; run `./Scripts/swiftgen.sh` after adding keys).
2. **Keep views thin** — views bind, render, and present. Move business logic, reusable calculations, destructive flows, import/export, sync orchestration, cross-model reconciliation, and multi-service action sequencing into services, coordinators, or presentation stores with focused tests.
3. **Reads** via `@Query` directly in views; **mutations** only through services — never write a model's properties from a view. A read a `@Query` can't do goes through a finder: only services call `LocalDataStore` (the `data_store_outside_services` lint rule).
4. **Views are `@MainActor`** implicitly; heavy work goes through services via `Task { await … }` — never block the body.
5. Sheets are driven by state: always `.sheet(item:)`, never `isPresented:`. Navigation destinations are enum values in the Kit's `Navigation/` folder; the project's navigation skill, when it has one, has the pattern.
6. Add a `#Preview` for components (see `adding-preview` skill) — skip full screens, editors, detent sheets.
7. **Synced models are read live** when the project's models sync: a `@Query` array or a held `@Model` can be invalidated by a sync merge mid-render. The project's notes for this skill and the `swiftdata-models` skill's have the accessors to read them with.
8. **One body for iPhone, iPad and Mac**, when the app ships on the Mac (`./Scripts/config.sh platforms`). Design for the iPhone, then let `NavigationSplitView`, toolbars, menus and keyboard shortcuts carry the wider layouts. `#if os(macOS)` is for a platform API (a modifier or control missing on one platform), never for a layout. Check both destinations (`validate-ui` skill).

## DesignKit vocabulary (use these, don't reinvent)

DesignKit grows with the features, so list what it has before writing a component (`ls DesignKit/Sources/DesignKit/Components/*`), and use the one that fits. Every app's DesignKit has:

- **Empty states**: `EmptyStateView` — never `ContentUnavailableView` directly. Search no-results: `EmptyStateView.search(text:)`. Pass bare `Button`s in the trailing closure — no style/controlSize at call site.
- **Colors**: the system's semantic colors first. `DesignColors.primaryBrand` is the app's tint (`.brandTint()` on the root view sets it), and `DesignColors.errorDestructive` the destructive one. A new color is a color set in DesignKit's asset catalog, with light and dark variants, exposed from `DesignColors`.
- **Buttons**: primary/CTA `.buttonStyle(.glassProminent)` + `.controlSize(.large)`; destructive adds `.tint(DesignColors.errorDestructive)`; secondary circular `.buttonStyle(.glass)` + `.buttonBorderShape(.circle)`. Never `.borderedProminent`.
- **Forms**: standard `Form` sections, `TextField`, `Picker`, `DatePicker`, `Stepper` and `Toggle`, unless DesignKit has a form field for the job. A form field two features need becomes a DesignKit component under `Components/FormFields/`.

When a view needs a component DesignKit lacks, first ask whether a standard SwiftUI component does the job (`Docs/vision.md`). If it doesn't, add the component to DesignKit under `Components/<Category>/` with a `#Preview`, in the same PR.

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

- [ ] Strings in LocalizationKit, in every language the app ships in (`localization` skill), and `./Scripts/swiftgen.sh` run
- [ ] Dark mode + at least one large Dynamic Type size checked, on each platform the app ships on (see `validate-ui` skill)
- [ ] Reduce Motion respected for any new animation
- [ ] `#Preview` added for new components
- [ ] Nontrivial workflows live behind services/stores with focused tests
- [ ] Builds clean via `./Scripts/build.sh`, and `./Scripts/build.sh --mac` when the app ships on the Mac
