---
description: Automatically apply all dart fixes (Alt+Enter / Accept All) and format the Flutter project
---

# /auto_fix — Alt+Enter (Accept All) Automation

Ye workflow automatically saare Dart/Flutter code fixes apply karta hai —
bilkul waise jaise Android Studio mein Alt+Enter → Accept All karte ho.

// turbo-all

## Step 1: Dart Fix Apply (Alt+Enter → Accept All)

Run dart fix to auto-apply all suggested quick fixes across the entire project:

```pwsh
dart fix --apply
```

## Step 2: Format All Dart Files

Auto-format all files in `lib/` folder:

```pwsh
dart format lib/
```

## Step 3: Verify — Check Remaining Errors

Run analysis to confirm no errors are left:

```pwsh
flutter analyze
```
