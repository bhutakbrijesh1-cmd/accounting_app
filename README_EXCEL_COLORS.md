# Universal Excel Color Parsing Module

Deterministically resolves the visible background color for Excel cells across Flutter, Node.js, and .NET.

## Core Algorithm (Priority A-E)

### A. NO FILL PRIORITY

If `fill.patternType == none`, return **Transparent** immediately. Do not inspect any other fields.

### B. HEX COLOR EXTRACTION

Normalize `hexCode` (remove `#`, prepend `FF` if 6-chars). Return as ARGB if valid.

### C. THEME + TINT LOGIC

Map `themeId` to the Office 365 Palette. Apply **Linear RGB Interpolation** for `tint`:

- `t < 0`: Interpolate toward black (`base * (1 + t)`).
- `t > 0`: Interpolate toward white (`base + (255 - base) * t`).

### D. INDEXED FALLBACK

Fallback to the legacy 64-color indexed mapping if Hex and Theme are missing.

### E. FINAL SAFETY

Return **White** (`0xFFFFFFFF`) as the absolute fallback.

---

## Office 365 Standard Theme Palette

| Index | Name | Hex (ARGB) |
| :--- | :--- | :--- |
| 0 | Background 1 | `0xFFFFFFFF` |
| 1 | Text 1 | `0xFF000000` |
| 2 | Background 2 | `0xFFE7E6E6` |
| 3 | Text 2 | `0xFF44546A` |
| 4-9 | Accent 1-6 | `0xFF5B9BD5`, `0xFFED7D31`, `0xFFA5A5A5`, `0xFFFFC000`, `0xFF4472C4`, `0xFF70AD47` |

---

## Reference Snippets

### Node.js (exceljs)

```javascript
function parseCellColor(cell) {
  const fill = cell.fill;
  if (!fill || fill.type !== 'pattern' || fill.pattern === 'none') {
    return { argb: '00000000' }; // Transparent
  }
  const color = fill.fgColor;
  if (color.argb) return color.argb;
  if (color.theme !== undefined) {
    const base = themePalette[color.theme];
    return applyTint(base, color.tint);
  }
  return 'FFFFFFFF'; // Safety
}
```

### .NET (EPPlus)

```csharp
public Color ParseCellColor(ExcelRange cell) {
    if (cell.Style.Fill.PatternType == ExcelFillStyle.None) return Color.Transparent;
    var bg = cell.Style.Fill.BackgroundColor;
    if (!string.IsNullOrEmpty(bg.Rgb)) return ColorTranslator.FromHtml("#" + bg.Rgb);
    // ... apply theme logic ...
    return Color.White;
}
```

## Unit Test Vectors (JSON)

1. `{ "fill": { "patternType": "none" } }` -> `00000000` (Transparent)
2. `{ "fill": { "fgColor": { "hexCode": "#336699" } } }` -> `FF336699`
3. `{ "fill": { "fgColor": { "theme": 4, "tint": 0.5 } } }` -> Accent 1 Lightened by 50%
