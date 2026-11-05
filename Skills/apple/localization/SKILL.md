---
name: localization
description: "Use when adding, modifying, translating, auditing, or referencing user-facing text in any language. Use when working with LocalizationKit, Strings enum, .strings/.stringsdict files, plurals, translations, or localized seed data. Use when the developer asks to translate, localize, add a new language, review translations, fix translation issues, do a full localization quality audit, or run a quality pass across all languages. Also use when translating the content the app ships with, such as seed data files. Also use to regenerate the Strings enum when the developer says 'regenerate strings' or 'run swiftgen', or when a `Strings.X.y` reference doesn't compile. NEVER hardcode user-facing strings in views — always go through LocalizationKit."
---

# Localization

This skill covers the full localization lifecycle for the app: adding new strings, translating them across all supported languages, adding new languages, and auditing existing translations for quality and consistency.

When `.dev/skills/localization.md` exists, read it first: the project's own additions to this skill, such as the domain its translations speak to, its examples, and the content it ships with that needs translating too.

## Supported Languages

The app's languages are the `.lproj` folders in LocalizationKit's resources (`ls LocalizationKit/Sources/LocalizationKit/Resources/`):

| Code | Role |
|------|------|
| `en` | **Source language** — all new strings start here |
| Every other language, such as `de` or `pt-PT` | Target |
| A regional variant, such as `en-GB` | **Regional variant** — only overrides specific strings |

English (`en`) is always the source of truth. All other languages translate from it, and every key must exist in English, or users see the key's fallback.

## File Locations

```
LocalizationKit/Sources/LocalizationKit/Resources/
├── en.lproj/
│   ├── Localizable.strings       # Key-value string pairs
│   └── Localizable.stringsdict   # Plural rules (XML)
├── <language>.lproj/             # One per target language
│   ├── Localizable.strings
│   └── Localizable.stringsdict
└── <regional variant>.lproj/
    └── Localizable.strings       # Only overrides that differ from its language
```

Generated output: `LocalizationKit/Sources/LocalizationKit/Generated/Strings.swift`
SwiftGen config: `LocalizationKit/swiftgen.yml`

## Your Role

When translating, you are a **professional translator** fluent in every supported language who knows the app's domain as well as its users do: you choose the term people actually use for it in each language, not a dictionary translation, and you have the linguistic skill to make every translation feel native.

## Tone and Voice

The app speaks to its users, from beginners just getting started to experienced ones. Translations must feel like they were written by a native speaker of each language, not machine-translated.

### Principles

1. **Straightforward without sacrificing warmth.** Say what you mean directly — no fluff, no filler. But don't be cold about it either. The app is a personal tool, not a corporate manual. "No entries yet" is better than both "You have not recorded any entries" and a bare "Empty". Be direct and human at the same time.

2. **Easy to understand.** Use simple, widely understood words. "Spent" not "debit transaction". When a domain term is standard and unavoidable, keep it — but don't pile on jargon. A beginner picking up the app for the first time should never feel lost.

3. **Consistent across languages.** The German version should feel the same as the Spanish version in personality. This means each language should aim for its own natural directness and warmth, not a literal word-for-word translation of the English.

### Translation Guidelines

- **Adapt, don't translate literally.** "Almost There!" in English might become "Estás cerca!" in Spanish rather than "¡Casi ahí!". Pick what sounds natural.
- **Preserve placeholders exactly.** `%@`, `%lld`, `%%` must remain untouched. They are code — changing them breaks the app.
- **Match formality level.** Use the informal "you" where the language has a choice (tú in Spanish, du in German, tu in French/Italian/Portuguese, je/jij in Dutch). The app is a personal tool, not a government form.
- **Domain terminology.** Some terms are kept in English in a domain's own language in many countries. Follow what native speakers of that language actually say for the app's domain. When in doubt, prefer the localized term.
- **Keep it short.** UI labels have limited space. Prefer concise translations. If the English is 2 words, the translation shouldn't be 6.
- **Plurals vary by language.** Russian has 3 plural forms, Arabic has 6. When adding a new language, research its plural categories and define all required forms in `.stringsdict`. English only needs `one` and `other`, but other languages may need `zero`, `two`, `few`, `many`.

## Workflows

### 1. Adding New Strings

When adding user-facing text to the app:

**Step 1 — Add to English `.strings`**

Edit `LocalizationKit/Sources/LocalizationKit/Resources/en.lproj/Localizable.strings`:

```
"newFeature.title" = "My Title";
"newFeature.emptyState" = "No items found";
```

Key naming convention: `feature.section.key` using dot notation and camelCase.
Examples: `root.empty.title`, `items.list.emptyTitle`, `actions.cancel`

**Step 2 — Translate to all target languages**

Add the same keys to every target language's `Localizable.strings` with proper translations. Follow the tone guidelines above.

**Step 3 — Run SwiftGen**

```bash
./Scripts/swiftgen.sh
```

This regenerates `Strings.swift` from the English `.strings` file. Only English is scanned — but all languages must have matching keys or users will see fallback English text.

Then build (`./Scripts/build.sh`): code that still uses a renamed or removed key only fails at compile time.

**Step 4 — Use in code**

```swift
internal import LocalizationKit

Text(Strings.NewFeature.title)
Text(Strings.NewFeature.emptyState)
```

SwiftGen converts dot-separated keys into nested enums: `newFeature.title` → `Strings.NewFeature.title`.

### 2. Adding Plural Strings

Plurals MUST go in `.stringsdict`, never in `.strings`. Don't try to handle plurals with conditional logic in code.

**Step 1 — Add to English `.stringsdict`**

Edit `LocalizationKit/Sources/LocalizationKit/Resources/en.lproj/Localizable.stringsdict`:

```xml
<key>newFeature.itemCount</key>
<dict>
    <key>NSStringLocalizedFormatKey</key>
    <string>%#@count@</string>
    <key>count</key>
    <dict>
        <key>NSStringFormatSpecTypeKey</key>
        <string>NSStringPluralRuleType</string>
        <key>NSStringFormatValueTypeKey</key>
        <string>lld</string>
        <key>one</key>
        <string>%lld item</string>
        <key>other</key>
        <string>%lld items</string>
    </dict>
</dict>
```

Always define both `one` and `other` forms, even if identical in English.

**Step 2 — Translate to all target languages**

Add the same key to every target language's `.stringsdict` with translated plural forms. Some languages need additional plural categories — always check what the language requires.

**Step 3 — Run SwiftGen and use**

```bash
./Scripts/swiftgen.sh
```

SwiftGen generates a function (not a property) for plural strings:

```swift
Text(Strings.NewFeature.itemCount(items.count))
```

### 3. Parameterized Strings (Non-Plural)

For strings with variable substitution without plural rules, use `%@` in `.strings`:

```
"newFeature.greeting" = "Hello, %@!";
```

SwiftGen generates:

```swift
Strings.NewFeature.greeting("World")  // "Hello, World!"
```

Translate the surrounding text in each language but keep `%@` intact.

### 4. Translating Existing Strings

When asked to translate strings that already exist in English but are missing or need updating in target languages:

1. Read the English `.strings` file to understand context and meaning
2. For each target language, read the existing translations to understand the established tone
3. Translate the missing or outdated keys, following the tone guidelines
4. Verify all keys match between English and the target language
5. If `.stringsdict` entries are involved, translate those too with correct plural forms

### 5. Adding a New Language

To add support for a new language (e.g., `ja` for Japanese):

1. Create the `.lproj` directory:
   ```
   LocalizationKit/Sources/LocalizationKit/Resources/ja.lproj/
   ```
2. Create `Localizable.strings` with ALL keys from `en.lproj/Localizable.strings`, translated
3. Create `Localizable.stringsdict` with ALL plural keys from `en.lproj/Localizable.stringsdict`, with the correct plural categories for that language
4. Research the language's plural rules (CLDR) and define all required forms
5. No SwiftGen change needed — it only reads English. But the new `.lproj` must be in the `Resources/` directory for the bundle to pick it up

### 6. Regional Variants (en-GB Pattern)

For regional variants that share most strings with their base language:

- Only override strings that actually differ (e.g., "organise" vs "organize", "customise" vs "customize")
- Don't duplicate the entire file — the system falls back to the base language for unoverridden keys
- See an existing variant's `Localizable.strings`, such as `en-GB.lproj/`, for the pattern (only a handful of overrides), when the app has one

### 7. Auditing Translations

When asked to audit, review, or check localizations:

1. **Missing keys** — Compare each language's `.strings` keys against English. Every key in English must exist in every target language.
2. **Placeholder integrity** — Verify that `%@`, `%lld`, `%%` placeholders match between English and each translation. A mismatch will crash the app.
3. **Tone consistency** — Read through translations looking for entries that are too formal, too verbose, too literal, or use jargon that a beginner wouldn't understand. Flag them.
4. **Untranslated strings** — Look for target-language entries where the value is still in English (copy-paste leftovers).
5. **Length** — Flag translations that are significantly longer than the English original — they may overflow in the UI.
6. **Plural completeness** — Verify each language's `.stringsdict` has the correct plural categories.
7. **Domain terminology** — Check that the app's terms are translated the way native speakers actually use them, not dictionary translations.

Present findings grouped by language with specific line references and suggested fixes.

### 8. Content the App Ships With

Content the app ships with, such as seed data, is user-facing too, so it's translated with the strings. The project's notes say where it is, which fields translate and which stay as they are. IDs and structure stay identical across the languages' files: only the translatable values change.

## Common Mistakes

- **Hardcoding strings in views** — Breaks localization. Always use `Strings.*`.
- **Adding plural text to `.strings` instead of `.stringsdict`** — Plurals only work via stringsdict.
- **Forgetting to run SwiftGen** — Code using new `Strings.*` keys won't compile.
- **Editing `Generated/Strings.swift` directly** — It gets overwritten on the next SwiftGen run.
- **Modifying placeholders in translations** — Changing `%lld` to `%d` or reordering `%@` parameters will crash the app.
- **Using `String(format:)` for plurals** — Won't handle language-specific plural rules correctly.
- **Putting the same key in both `.strings` and `.stringsdict`** — `.stringsdict` takes precedence, causing confusion.
- **Adding keys to target languages but not English** — SwiftGen only reads English. The key won't generate a `Strings.*` accessor.
- **Using `lld` format specifier inconsistently** — Always use `lld` (64-bit integer) in stringsdict.
- **Translating only `.strings` but forgetting `.stringsdict`** — Plural strings will show in English.
