/// The web's Lucide icon names (cards, the card AI) → SF Symbols (DESIGN.md, "Icons").
public enum LucideSymbols {
  public static let map: [String: String] = [
    "house": "house", "receipt-text": "doc.text", "chart-pie": "chart.pie", "landmark": "building.columns",
    "sparkles": "sparkles", "layout-grid": "square.grid.2x2", "settings": "gearshape", "upload": "square.and.arrow.up",
    "file-up": "doc.badge.arrow.up", "download": "arrow.down.circle", "circle-alert": "exclamationmark.circle",
    "check": "checkmark", "hard-drive": "internaldrive", "log-out": "rectangle.portrait.and.arrow.right", "moon": "moon",
    "sun": "sun.max", "flask-conical": "flask", "banknote": "banknote", "wallet": "wallet.bifold", "receipt": "receipt",
    "percent": "percent", "scale": "scalemass", "trending-up": "chart.line.uptrend.xyaxis",
    "trending-down": "chart.line.downtrend.xyaxis", "piggy-bank": "banknote.fill", "calendar": "calendar",
    "chart-line": "chart.xyaxis.line", "gauge": "gauge.with.dots.needle.33percent", "coins": "dollarsign.circle",
    "briefcase": "briefcase", "heart-pulse": "heart.text.square", "shield": "shield",
    // Used by the web's own screens.
    "chart-candlestick": "chart.bar.xaxis", "gem": "diamond", "building-2": "building.2", "chart-column": "chart.bar",
    "scan-text": "text.viewfinder", "chart-no-axes-combined": "chart.bar.xaxis", "trophy": "trophy",
    "calculator": "plus.forwardslash.minus", "brain": "brain", "clock": "clock", "history": "clock.arrow.circlepath",
    "message-circle": "bubble.left", "layout-dashboard": "rectangle.3.group", "search": "magnifyingglass",
    "eye": "eye", "eye-off": "eye.slash", "lock": "lock", "server": "server.rack", "key-round": "key",
    "info": "info.circle", "triangle-alert": "exclamationmark.triangle", "paperclip": "paperclip", "pencil": "pencil",
    "trash-2": "trash", "plus": "plus", "x": "xmark", "copy": "doc.on.doc", "external-link": "arrow.up.right.square",
    "refresh-cw": "arrow.clockwise", "rotate-ccw": "arrow.counterclockwise", "file-text": "doc.text",
    "palette": "paintpalette", "monitor-smartphone": "macbook.and.iphone", "shield-check": "checkmark.shield",
    "wand-sparkles": "wand.and.sparkles", "asterisk": "asterisk", "cpu": "cpu", "files": "doc.on.doc",
    // Accounts, movement categories and Análisis' insights (shared/utils/money.ts, analysis.ts).
    "credit-card": "creditcard", "hand-coins": "dollarsign.circle", "shopping-basket": "basket", "car": "car",
    "utensils": "fork.knife", "shopping-bag": "bag", "ticket": "ticket", "repeat": "repeat", "plane": "airplane",
    "arrow-down-left": "arrow.down.left", "arrow-left-right": "arrow.left.arrow.right", "circle-dashed": "circle.dashed",
    "arrow-up-right": "arrow.up.right", "arrow-down-right": "arrow.down.right", "store": "storefront",
    "badge-alert": "exclamationmark.triangle", "sparkle": "sparkle", "badge-check": "checkmark.seal",
    "search-x": "magnifyingglass", "calendar-clock": "calendar.badge.clock", "house-plus": "house",
    // The icons a category of the user's may have (NewCategory.vue).
    "tag": "tag", "paw-print": "pawprint", "baby": "stroller", "graduation-cap": "graduationcap", "gift": "gift",
    "dumbbell": "dumbbell", "shirt": "tshirt", "book-open": "book", "gamepad-2": "gamecontroller", "music": "music.note",
    "coffee": "cup.and.saucer", "wrench": "wrench.adjustable", "heart": "heart", "smartphone": "iphone",
    "scissors": "scissors", "fuel": "fuelpump", "hand-heart": "heart.circle",
  ]

  /// "i-lucide-banknote" or "banknote" → its SF Symbol; `square.grid.2x2` when there's none.
  public static func symbol(_ lucide: String) -> String {
    map[lucide.hasPrefix("i-lucide-") ? String(lucide.dropFirst(9)) : lucide] ?? "square.grid.2x2"
  }
}
