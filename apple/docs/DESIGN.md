# Design: a native FinBites for iPhone, iPad and Mac

The native app does everything the web app does (the screen-by-screen list is below). It should feel like an app
Apple could have shipped: system navigation, system controls, Liquid Glass from the system bars, SF Pro, SF Symbols,
and the platform's own gestures and shortcuts. Don't copy the web's layout pixel for pixel. Copy its **features,
words and numbers**, then make each screen the way iOS and macOS do it.

The web app is the reference for behaviour and copy. Each section below names the Vue files to read
(`app/pages/*.vue`, `app/components/*.vue`).

## Rules

- **Never use serif fonts.** Only the system font: SF Pro for text, SF Mono for code. Never `Font.Design.serif`
  or New York, and no bundled fonts. Use text styles (`.largeTitle` … `.caption2`) so Dynamic Type
  works.
- **Numbers.** Every amount is formatted by FinanceCore's `eur` / `eur0` / `pct` (PARITY.md) so it reads exactly like
  the web (`12.345,68 €`), with `.monospacedDigit()`. Changing values animate with `.contentTransition(.numericText())`
  unless Reduce Motion is on.
- **Spanish (Spain).** The development language is `es`. Every string is in `Localizable.xcstrings`, copied from the
  web's wording; plurals use the catalog's plural variants ("1 nómina" / "N nóminas"). The app is also in Catalan,
  Basque, Galician, Occitan and English (docs/I18N.md); dates follow the app's language, amounts keep the Spanish
  format.
- **System components first:** `List`, `Form`, `Table` (Mac/iPad), `Chart`, `Menu`, `confirmationDialog`,
  `ContentUnavailableView`, `.searchable`, `.refreshable`, `.swipeActions`, `.contextMenu`, `ShareLink`,
  `.fileImporter`, `.quickLookPreview`, `.inspector`, `.sheet` with `.presentationDetents`.
- **Liquid Glass comes from the system.** Bars, tab bars, sidebars, toolbars and sheets get it automatically on
  iOS/macOS 26. Add `.glassEffect` only to the few floating controls listed below. Don't put glass on content
  cards.
- **Targets.** iOS 26.4+ and macOS 26.4+ (AGENTS.md says why). iPad gets the iPhone code with sidebar and inspector
  layouts.

## Colours

| Token | Light | Dark | Use |
|---|---|---|---|
| Accent | `#1d4ed8` (blue-700) | `#60a5fa` (blue-400) | `AccentColor` asset: buttons, selection, links |
| Canvas | system grouped background | system grouped background | Don't copy the web's `#f5f7fa` / `#0f172a`: use the system's |
| Success | `.green` | `.green` | "Cuadra", net, "a devolver", gains |
| Warning | `.orange` | `.orange` | "Revisar", payslips that don't add up |
| Error | `.red` | `.red` | "a pagar", losses, errors |

**Chart palette.** These are the web's chart colours (Tailwind values), as named colours in the asset catalog with the
same value in light and dark:

| Category / series | Name | Hex |
|---|---|---|
| Líquido | `chart1` | `#10b981` (emerald-500) |
| IRPF | `chart2` | `#0ea5e9` (sky-500) |
| Seguridad Social | `chart3` | `#f59e0b` (amber-500) |
| Acciones ESPP | `chart4` | `#8b5cf6` (violet-500) |
| Anticipos | `chart5` | `#94a3b8` (slate-400) |
| En especie | `chart6` | `#fb7185` (rose-400) |
| Otros y flex | `chart7` | `#5eead4` (teal-300) |
| Acciones RSU (Evolución) | `chart8` | `#be123c` (rose-700) |
| Incentivos (Evolución) | `chart9` | `#0369a1` (sky-700) |
| Bruto (Evolución) | `chart10` | `#4338ca` (indigo-700) |

`Cat.color` in the UI package maps FinanceCore's `Cat` to these, in `CATEGORIES` order.

**Tapping a chart.** Every chart shows the values of the bar or point under the finger in a glass pill at its top, with
a line down to it (`chartValues` in FinanceUI): each series with its colour, or the one value. Tapping the same bar
again, or the pill, hides it; where a bar is something to open (a payslip on Resumen, a month on Evolución) the pill
has a chevron and opens it. Ring charts (`sectorTap`) dim the other parts and say the one tapped in the middle, in place
of the total. Resumen's split bar doesn't: its legend says each part.

**A chart's kind.** A button at a chart's top right, beside its title (`ChartKindMenu`), draws it as bars, lines or an
area (`KindMark`), and a split of a whole (Reparto del bruto, an Asistente chart of one series) as a ring too. Each
chart keeps the choice (`@AppStorage("chart.<name>")`); Evolución and Tipo de retención, until one is picked, use
lines by month and bars by year. An Asistente chart keeps it while it's on screen.

## Structure

### Navigation

FinBites is laid out like the personal finance apps people already know (Monarch, Copilot, Emma, a bank's own app):
a home that says how your money is today, then the places you go from it. The web and the native apps share the
same sections and words; each platform shows them its own way.

| Section | Web | SF Symbol | What it is |
|---|---|---|---|
| **Inicio** | `/` | `house` | Today: net worth, this month, what needs you, upcoming payments, latest movements, accounts, your pay, your tax return |
| **Cuentas** | `/cuentas` | `wallet.bifold` | Banks, cards, cash, portfolios and what they add up to |
| **Movimientos** | `/movimientos` | `arrow.left.arrow.right` | Everything in and out |
| **Análisis** | `/analisis` | `chart.bar` | Where the money goes, month by month; recurring payments; payslips against deposits |
| **Inversiones** | `/inversiones` | `chart.xyaxis.line` | Portfolios, what they're worth and what they've made |
| **Documentos** | `/documentos` | `folder` | Every file uploaded (statements, a broker's PDFs, payslips, work documents), what each brought, its file; removing one asks whether what it brought goes too. Web only so far |
| **Sueldo** | `/sueldo` | `banknote` | The payslip dashboard (what used to be «Resumen»), with **Nóminas** and **Desglose** under it |
| **Renta** | `/renta` | `building.columns` | The tax return estimate |
| **Asistente** | `/asistente` | `sparkles` | Ask about your money, with **Tableros** under it |

Sidebar groups (web, iPad, Mac): «Tu dinero» (Inicio, Cuentas, Movimientos, Análisis, Inversiones; Documentos on the web), «Sueldo e
impuestos» (Sueldo, Nóminas, Desglose, Renta on iPad/Mac; Sueldo and Renta on the web, where Nóminas and Desglose are
tabs at the top of Sueldo) and «Con IA» (Asistente, Tableros; on the web Tableros is a tab at the top of Asistente).
Ajustes is in the account menu at the bottom of the sidebar (the web, iPad), the Settings scene (Mac, ⌘,) or the
account button (iPhone).

**Mac:** its own native app (the `FinBitesMac` target, AppKit underneath, not Catalyst or the iPad app), on the same
screens. A `NavigationSplitView` with a source-list sidebar: Buscar at the top, the three groups, and at its foot the
sync status (or the upload queue while it reads) and Ajustes. Movimientos is a sortable `Table` (⌘/⇧-click and ⌘A to
select, a context menu for one row or the selection, double-click to open). Settings is a window of panes: General,
Datos, Inteligencia, Privacidad.

**iPhone tab bar:** Inicio · Movimientos · Análisis · Sueldo · Asistente.
- Cuentas and Inversiones are pushed from Inicio (its «Patrimonio» and «Cuentas» sections, «Ver todas ›»).
- Nóminas, Desglose and Renta are pushed from Sueldo (rows at its top: «Nóminas de 2026 ›», «Desglose ›», «Renta 2026 ›»),
  and Renta also from Inicio's «Tu renta» card.
- Tableros is pushed from Asistente (a toolbar button, `square.grid.2x2`).
- Settings open from the account button (`person.crop.circle`, top leading on Inicio, top trailing elsewhere) as a
  sheet, like the App Store's. In demo mode it gets a dot.

**Phone web tab bar:** Inicio · Movimientos · Análisis · Sueldo · Más (Cuentas, Inversiones, Documentos, Renta,
Asistente, Tableros, Ajustes and the preferences). The lite web image, which has payslips only: Inicio (the payslip dashboard) ·
Nóminas · Renta · Asistente · Más.

**Adding things.** One «Añadir» menu everywhere (the sidebar's main button on the web; `plus` in the toolbar natively):
Subir nóminas, Importar extracto, Conectar un banco (when the server can), Añadir una cuenta. ⌘O still uploads
payslips on the Mac. On the web, ⌘K opens a command palette with every section and these actions.

```swift
TabView(selection: $model.tab) {
  TabSection("Tu dinero") {
    Tab("Inicio", systemImage: "house", value: AppTab.inicio) { InicioView() }
    Tab("Cuentas", systemImage: "wallet.bifold", value: AppTab.cuentas) { CuentasView() }        // iPad/Mac only
    Tab("Movimientos", systemImage: "arrow.left.arrow.right", value: AppTab.movimientos) { MovimientosView() }
    Tab("Análisis", systemImage: "chart.bar", value: AppTab.analisis) { AnalisisView() }
    Tab("Inversiones", systemImage: "chart.xyaxis.line", value: AppTab.inversiones) { InversionesView() } // iPad/Mac only
  }
  TabSection("Sueldo e impuestos") {
    Tab("Sueldo", systemImage: "banknote", value: AppTab.sueldo) { SueldoView() }
    Tab("Nóminas", systemImage: "doc.text", value: AppTab.nominas) { NominasView() }                // iPad/Mac only
    Tab("Desglose", systemImage: "list.bullet.rectangle", value: AppTab.desglose) { DesgloseView() } // iPad/Mac only
    Tab("Renta", systemImage: "building.columns", value: AppTab.renta) { RentaView() }               // iPad/Mac only
  }
  TabSection("Con IA") {
    Tab("Asistente", systemImage: "sparkles", value: AppTab.asistente) { AsistenteView() }
    Tab("Tableros", systemImage: "square.grid.2x2", value: AppTab.tableros) { TablerosView() }      // iPad/Mac only
  }
  Tab(value: AppTab.buscar, role: .search) { BuscarView() }                                          // iPad/Mac only
}
.tabViewStyle(.sidebarAdaptable)
.tabBarMinimizeBehavior(.onScrollDown)
.tabViewBottomAccessory(isEnabled: model.uploads.busy) { UploadAccessory() }   // "Leyendo nóminas… 2/5"
```

- **Upload progress.** While PDFs are being read, the tab view's **bottom accessory** shows "Leyendo nóminas… 2/5"
  with a small progress ring; tapping it opens the upload sheet. On the Mac, put it in the sidebar's bottom bar.

### The year

The selected year is shared by Sueldo, Nóminas, Desglose and Renta (`AppModel.year`). As on the web:

- it defaults to the newest year with payslips;
- it moves to the newest if the chosen year has none;
- tapping a year in "Año a año" or opening a payslip sets it.

Put it in the toolbar as a `Menu` showing the year ("2026 ⌄"), listing the years newest first. On the Mac, add View ›
"Ejercicio anterior" ⌘[ and "Ejercicio siguiente" ⌘]. Each screen's title is its name, and its
`.navigationSubtitle` gives the context ("2026 · 11 nóminas").

### Shared toolbar items

On data screens:

- the year menu;
- **"Ocultar cifras"** (`eye` / `eye.slash`);
- **«Añadir»** (`plus`), the menu from Navigation; its «Subir nóminas» keeps ⌘O on the Mac.

Group them with `ToolbarSpacer` the way iOS 26 groups glass buttons.

### Dialogs

| Web | Native |
|---|---|
| Bottom sheet / modal (AppSheet) | `.sheet` with `.presentationDetents([.medium, .large])` on iPhone; a sheet or `.inspector` on iPad/Mac |
| Side panel (payslip detail) | `.inspector` on iPad and Mac; a pushed view on iPhone (from the list) or a sheet (from a chart) |
| Popover confirm (delete) | `confirmationDialog` with a `.destructive` button, the web's question as the title |
| `confirm()` (reset cards, restart renta) | `confirmationDialog` |
| Toast, success | A short banner at the top (`.overlay` with `.transition(.move(edge: .top))`) plus `.sensoryFeedback(.success, …)`. Gone after 3 s |
| Toast, error | The same banner in red with the message, or an `alert` when the user must act |
| "Deshacer" toast (widget removed) | A banner with "Deshacer", and `UndoManager` (⌘Z on Mac and iPad keyboards) |
| `dismissible=false` sheets | `.interactiveDismissDisabled()` |

### Empty state (NoData)

Every data screen without payslips shows `ContentUnavailableView`:

- label "Entiende a dónde va cada euro de tu sueldo", image `doc.text.magnifyingglass`;
- description "Sube tus nóminas en PDF y FinBites te enseña tu sueldo, tus impuestos y tu renta, mes a mes y año a
  año.";
- actions "Subir nóminas" (prominent) and "Ver una demo".

Under it, the three steps (Sube tus nóminas / La IA las lee / Entiende tu dinero) as a `Grid` of icon, title and text,
with the web's wording (`app/components/NoData.vue`).

## Onboarding

Shown on first launch, and again after "Borrar todos mis datos", signing out of the last server, or deleting the
account. On iPhone it's a full-screen `NavigationStack` with a page progress indicator. On iPad and Mac it's a sheet of
about 560 × 680 pt. Every step has "Atrás"; nothing is saved until the last step.

```
Bienvenida ─▶ ¿Dónde guardamos tus datos? ─┬─▶ iCloud ───────────────────┐
                                           └─▶ Servidor ─▶ Iniciar sesión ┤
                                                                         ▼
                                              ¿Qué IA lee tus nóminas? ─▶ (Tu propia IA: conexión) ─▶ Añade tus nóminas ─▶ app
```

**1. Bienvenida**

- The app icon (large), "FinBites", then "Entiende a dónde va cada euro de tu sueldo".
- Three rows with SF Symbols:
  - `doc.badge.arrow.up` "Sube tus nóminas en PDF": "Los PDF que te da tu empresa, todos a la vez."
  - `sparkles` "La IA las lee": "Saca cada concepto e importe, sin tu IBAN ni tu DNI, y comprueba que cuadra."
  - `chart.pie` "Entiende tu dinero": "A dónde va tu bruto, cómo cambia cada año y cuánto te devolverá la renta."
- Button "Empezar" (`.borderedProminent`, `.controlSize(.large)`).

**2. ¿Dónde guardamos tus datos?**

Two large selectable cards (a `Button` per card with a checkmark when chosen, not a `Picker`):

- `icloud` **En este dispositivo**: "Tus nóminas se guardan en tu iPhone y se sincronizan con iCloud en tus otros
  dispositivos. Sin cuentas ni servidores."
- `server.rack` **En mi servidor de FinBites**: "Conéctate al servidor que ya usas en la web y verás las nóminas
  que ya tienes."

Footnote: "Puedes cambiarlo después en Ajustes › Datos." Then "Continuar".

**3a. iCloud**

Check `CKContainer.accountStatus()`.

- Available: a green check, "Se sincronizará con iCloud ({nombre} si hay)", then go on.
- Not signed in: "No has iniciado sesión en iCloud. Tus datos se guardarán solo en este dispositivo hasta que lo
  hagas." Buttons "Continuar así" and "Abrir Ajustes" (`UIApplication.openSettingsURLString` on iOS).

**3b. Servidor**

- A URL field: "Dirección del servidor", placeholder `https://nominas.ejemplo.es`, keyboard `.URL`, no autocapitalise.
  Add `https://` if no scheme is given.
- "Conectar" calls `GET /api/native/info` (SERVER_API.md) and handles each answer:

  | Answer | Message |
  |---|---|
  | Not FinBites / unreachable | "No encuentro un servidor de FinBites en esa dirección." |
  | `mode: "lite"` | "Ese servidor es FinBites Lite: guarda las nóminas en el navegador y no tiene cuentas. Elige «En este dispositivo»." |
  | `setupNeeded` | "Ese servidor aún no está configurado. Termina la configuración en la web: {url}/setup" with a link |
  | `api` without 1 | "Ese servidor es de una versión anterior: actualízalo para usar la app." |
  | `minimumBuild` above the app's | "Actualiza la app para conectarte a ese servidor." with an App Store link |
  | `http://` to a public host | "Usa una dirección https." App Transport Security allows plain http only for local network hosts (`NSAllowsLocalNetworking`) |

- Then sign in: Email, Contraseña, "Entrar". Below it, "¿No tienes cuenta? Crear cuenta" when `signup` is `open`, or
  "Crear cuenta (solo con invitación)" when it's `invite`. Hide it when `closed`.
- The create form has Nombre, Email and Contraseña ("Mínimo 8 caracteres").
- Show server errors as they come (SERVER_API.md lists them). Use `.textContentType(.username / .password /
  .newPassword)` so Passwords and passkeys autofill works.
- Signed in: "Hola, {nombre}" and, if the server already has data, "Tienes 41 nóminas de 2023 a 2026".

**4. ¿Qué IA lee tus nóminas?**

The options from AI.md, each a selectable card with a short line:

- `apple.intelligence` **Apple Intelligence**: "En tu iPhone, privado. Si hace falta, con Private Cloud Compute de
  Apple." (Shown disabled with the reason when it isn't available.)
- `server.rack` **La IA de tu servidor**: "La que configuraste en el servidor." Server mode with `info.ai.server`
  only.
- `key` **Tu propia IA**: "OpenAI, Anthropic, Ollama, LM Studio u otra compatible, con tu clave."
- **Ahora no**: a text button: "Podrás elegirla después en Ajustes."

Choosing "Tu propia IA" pushes the connection form:

- Proveedor (Compatible con OpenAI / Anthropic);
- URL de la API (opcional);
- Clave de API (`SecureField`);
- "Probar conexión", which lists the models;
- Modelo (a `Picker`; the first is the default).

The web's AiForm has the same fields and texts.

**5. Añade tus nóminas** (skipped when a server account already has payslips)

- Buttons:
  - "Elegir PDF" (`.fileImporter`, PDF, multiple);
  - "Escanear con la cámara" (iOS, VisionKit);
  - "Importar copia JSON";
  - "Ver una demo";
  - "Más tarde".
- Choosing files starts the upload and opens the app on Nóminas with the upload sheet showing.

## The screens

Each section lists what the web has (`app/pages/…`) and how it's built natively.

### Inicio (`index.vue`, `HomePanel.vue`)

The home. It answers «¿cómo voy?» in one screen, then sends you where to act. Every block is a card with a title, at
most a few rows, and a «Ver …» link to its section; a block with nothing to say isn't shown. Order (one column on
phones; two columns on wide screens, the first two side by side):

1. **Patrimonio** — the net worth (`netWorth.total`) in large type, Tienes {assets} and Debes {debts} as two small
   figures under it, and «{n} cuentas ›» as its link. Without accounts, a setup card instead: «Añade tus cuentas»
   with Conectar un banco / Importar extracto / Añadir una cuenta.
2. **Este mes** — the month's name; Entradas, Gastos and Te queda (Entradas − Gastos) from `/api/analysis`
   (this month); a bar of the spending against the usual month («Llevas {spent} de unos {usual} al mes»), and «Tu
   nómina debería llegar hacia el {date}» when there's a date. «Ver análisis ›».
3. **Para revisar** — only when something needs the person, one row each with the action as a button:
   bank permissions expired, failing or ending within 7 days («Renovar»); spending without a category («Clasificar»);
   payslips that don't add up («Ver», to Nóminas); a payslip whose deposit doesn't match or is missing («Ver»);
   deposits that look like pay without a payslip
   («Subir nóminas»); price rises in recurring payments. Nothing to review: the card isn't shown.
4. **Próximos pagos** — recurring payments due in the next 30 days, soonest first (the payee's avatar and name, «en 3
   días» / the date, amount), and «{monthly} al mes en pagos periódicos». Each opens its payee's page (one added by
   hand, its editor); «Ver todos ›» opens Pagos periódicos.
5. **Últimos movimientos** — the latest six, as Movimientos shows them. «Ver todos ›».
6. **Cuentas** — up to six accounts by size, with their balances. «Ver todas ›».
7. **Tu sueldo** — the latest payslip (month, net, «de {gross} brutos»), the year's net so far and the share kept.
   «Ver sueldo ›». Without payslips: «Sube tus nóminas y FinBites te enseña tu sueldo, tus impuestos y tu renta.»
   with «Subir nóminas».
8. **Tu renta {year}** — the estimate (a devolver in green / a pagar in red) and «Ver renta ›».
9. **Pregunta a FinBites** — a question field with a sparkle, «¿Cuánto me devolverá la renta?» as its
   placeholder; sending it opens the Asistente with that question asked in a new conversation (the web: `/asistente?q=`).
   The assistant knows the payslips, the renta and the rules, not the movements, so the copy doesn't promise more,
   and the field is only there once there are payslips.

With no accounts and no payslips at all, Inicio is one welcome card with the three ways in (Conectar un banco,
Importar extracto, Subir nóminas) and «Ver una demo». On the device (no server), Este mes, Para revisar and
Próximos pagos use what the device can work out from its own movements, or are left out. Natively that means: Este
mes adds up the month's movements the way the server does (no transfers, savings or investments; the usual month is
the average of the three before) without the payday line or «Ver análisis ›»; Para revisar has the spending without a
category and the payslips that don't add up; Próximos pagos needs the server.

### Sueldo (`sueldo.vue`, `PaySummary.vue`; it was «Resumen» at `/`)

A `ScrollView` with a `LazyVStack` of sections. On iPad and Mac it's laid out in columns with
`ViewThatFits` / `Grid`.

First, the questions the payslips need answered (`MemoryQuestions.vue`, FinanceCore `pendingQuestions`): today the
ESPP plan's discount, once a payslip buys shares and no memory has it. A number field (0–90 %, the example "100 € de
la nómina compran …" as it's typed), Guardar, "No tiene descuento" (0) and "Ahora no" (until the app opens again). The
answer is the `esppDiscount` memory. The upload sheet shows the same questions once its payslips are read.

1. **Hero.**
   - "2026 · 11 nóminas" (caption), "Has cobrado" (subheadline), the year's net in `.largeTitle.bold()`.
   - "netos, de {bruto} brutos. Te quedas el {x %}." with the percentage in green.
   - When the year has ESPP or RSU: "Invertido en acciones" (ESPP + RSU) and "Valen hoy" (the year's lots at today's
     price, with the gain %), or "Escribe el ticker de tu empresa en Tus acciones." without a quote.
   - The gross split as one horizontal stacked bar (a `Chart` with one `BarMark` per category, `.chartXAxis(.hidden)`,
     rounded ends, categories under 0,50 € left out).
   - The legend below as a two-column grid: colour dot, name, %, €. Under "Acciones ESPP", with a discount:
     "A precio de mercado {esppMarket}".
   - Caption "Tu bruto, repartido: lo verde llega a tu cuenta."
2. **Tus cifras (cards).**
   - iPhone: a horizontal `ScrollView` with `.scrollTargetBehavior(.viewAligned)` and `.containerRelativeFrame` (about
     2.2 cards on screen). iPad and Mac: a `LazyVGrid` of 3 or 5 columns.
   - Each card: icon (SF Symbol from the Lucide map), label, value (`.title2.bold()`, green or red by tone), and the
     hint. A hint starting with `+x %` or `p.p.` becomes a capsule with an arrow (`arrow.up.right` / `arrow.down.right`).
   - Broken formula: "—" and "Fórmula no válida: …".
   - **Edit** ("Personalizar tarjetas" in the section's `…` menu, or a long press on a card → "Editar tarjetas"):
     - each card shows a remove button (`minus.circle.fill`, removes at once) and draggable to
       reorder (`.draggable` / `.dropDestination`, or `onMove` in an `EditButton` list on iPhone), which is easier than
       the web's arrows;
     - a dashed "Añadir tarjeta" tile;
     - a bar with "Restablecer" (confirm "¿Volver a las tarjetas de siempre? Se borran las que has creado o cambiado.")
       and "Listo".
   - Tapping a card in edit mode opens the **card editor** sheet (`CardEditor.vue`):
     - an AI prompt field ("Pídesela a la IA" / "Pídele un cambio a la IA") with "Crear con IA" / "Cambiar con IA";
     - a live preview "Vista previa · 2026";
     - a `Form` with Título, Icono (a searchable SF Symbol picker over the Lucide names in the map), Valor, Detalle and
       Color (Ninguno / Verde / Rojo, written as `''`, `'success'` and `'error'`);
     - a `DisclosureGroup` "Qué puedo usar en las fórmulas";
     - Cancelar / Guardar. Guardar is disabled without a label, without a value, or with a formula error.
3. **Mes a mes.**
   - A segmented `Picker` "Reparto" / "Bruto y líquido".
   - A `Chart` of the year's payslips by month label ("Ene", "Ene 2"):
     - Reparto: stacked `BarMark`s by category;
     - the other view: grouped Bruto and Líquido (`.position(by:)`).
   - Hint: "A dónde fue el bruto de cada nómina. Toca un mes para abrir su nómina."
   - `chartXSelection` + `.onTapGesture` opens that payslip.
   - Heights: 240 pt on iPhone, 300 pt on iPad and Mac.
4. **Tus acciones** (`SharesCard.vue`), only if there's ESPP or RSU:
   - the total, large: «Invertido en acciones» (ESPP and RSU), or «Valen hoy» with a quote, with the gain (€ and %)
     in a green or red capsule and how many shares;
   - one bar split ESPP (chart4) and RSU (chart8), with the two totals under it;
   - a row a year: the year, its amount (with a quote, what it's worth and its gain %) and a bar as long as that
     amount is of the longest year's;
   - at the foot, the quote line with «Cambiar», or the ticker field ("Ticker, p. ej. IBM") with "Ver", and the hint
     ("ESPP con tu descuento del {x %}." when there is one).
5. **Evolución** (`TrendChart.vue`):
   - Años / Meses and Valor / Año contra año / Mes contra mes pickers;
   - metric toggles as capsule buttons (at least one stays on);
   - bars for years, lines for months;
   - the second chart "Tipo de retención".
6. **Año a año.**
   - A `List` section, one row per year: year, "N nóminas · IRPF €", net, "líquido de {bruto}", and a dot on the
     selected year. Tapping a row selects the year.
   - On Mac and iPad, a `Table` with the web's columns: Año, Nóminas, Bruto salarial, Atribuido al año, Líquido, IRPF
     retenido, Seg. Social, ESPP, Renta estimada.
7. **iPhone only:** rows at the top push Nóminas, Desglose and Renta of the year.

### Nóminas (`nominas.vue`, `PayslipDetail.vue`)

- **Toolbar:** the year menu, then "Exportar" as a `Menu` with "CSV (Excel)" and "JSON (copia completa)" through
  `ShareLink` / `fileExporter`, both covering **all years** as on the web.
- **Header:** three figures, Nóminas, Bruto and Líquido (whole euros on iPhone).
- **Review banner:** "Una nómina no cuadra" / "N nóminas no cuadran" (orange), with "Ábrela para ver qué falla y
  léela de nuevo con otro modelo."
- **List:** `List` with `.insetGrouped` on iPhone.
  - Each row: a month tile ("Ene"), the month name, a ⚠ if it needs review, "{tipo} · IRPF x %", then the net and
    "de {bruto}" on the right.
  - Swipe actions: "Eliminar" (destructive, with confirmation) and "Releer". The context menu has Abrir PDF,
    Compartir PDF, Releer, Eliminar.
- **Mac and iPad:** a `Table` with sortable columns:
  - Periodo, Bruto, Deducciones, Líquido, IRPF %;
  - Estado: "Cuadra" with `checkmark.circle.fill` in green, or "Revisar" with `exclamationmark.triangle.fill` in
    orange;
  - 📎 as `paperclip`.

  Totals ("Total 2026") go in a footer row under the table.
- `.searchable` filters by month, type or concept. On the Mac the search field and "Exportar" sit over the table, in its
  card.
- **Detail** (`.inspector` on iPad, the window's inspector on the Mac, pushed on iPhone), titled "Nómina de Marzo 2026":
  - **Toolbar:**
    - ‹ › to the previous or next payslip across all years (⌘↑ / ⌘↓ on the Mac);
    - the type badge;
    - a **PDF** menu with Ver (Quick Look), Compartir, Reemplazar…, or "Añadir PDF" when there is none;
    - **Releer** (a menu of engines and models);
    - Eliminar (confirm "¿Eliminar la nómina de {Mes Año}? No se puede deshacer.").
  - **Review alert** when it doesn't add up: "Revisa esta nómina", with `note` and "No cuenta como fiable hasta que
    cuadre: prueba «Releer» con otro modelo."
  - **Summary:**
    - "Líquido a percibir" with a "Cuadra" badge, and the net, large;
    - three tiles: Bruto, Deducciones (−€) and Retención IRPF (%).
  - **Ingreso en el banco** (server only, `GET /api/payslips/:id/deposit`): the deposit that paid it, with its payee,
    "Ingresado el {fecha}", the amount and its status (Cuadra / Distinto). It opens the movement. When none is found:
    "No encuentro su ingreso en tus cuentas." (or "Aún no ha llegado."). «Elegir/Cambiar el ingreso» opens a picker of
    the money that came in from its month to the end of the next, nearest its net first, searchable. A hand-picked one
    says "Lo elegiste tú." and offers «Volver a lo automático». Análisis's «Nóminas y su ingreso» rows open the payslip.
  - **Conceptos:** a "Devengos" section with the gross in its header, then its lines; "Deducciones" the same with
    −total; then a green "Líquido" row.
  - **Acumulados y bases:** Base de cotización, Cotización acumulada, Base IRPF acumulada, Retención IRPF acumulada,
    Plan de pensiones (empresa).
  - **Cotiza la empresa · {total}:** "Lo paga tu empresa aparte: no sale de tu sueldo.", then each line with
    "(Informativo)" removed.
  - **Native addition: "Editar".** Only for payslips that need review. A `Form` over the payslip's lines and totals.
    It recomputes `check` live, saves with `PUT payslips/:id` (server) or locally, and shows "Cuadra" once it adds up.
- **On the Mac,** a payslip can open in its own window (`WindowGroup(for: Payslip.ID.self)`, double-click a row).

### Upload (`UploadModal.vue`)

A sheet (iPhone `.large`, Mac 520 pt wide). Its title follows its state:

| State | Title |
|---|---|
| Choosing files | "Subir nóminas" |
| Reading | "Leyendo nóminas" |
| Finished | "Nóminas leídas" |
| JSON import | "Importar copia JSON" |

**Choosing files:**

- A drop area on iPad and Mac ("Arrastra aquí tus nóminas en PDF") and the buttons "Elegir PDF", "Escanear" (iOS) and
  "Importar copia JSON".
- The three explainer steps, Leer / Extraer / Comprobar.
- The AI line: which engine will read them, with a `Menu` to change it. With Apple Intelligence it says "En tu
  iPhone, sin enviar nada" or "Con Private Cloud Compute si hace falta".
- "Leer N PDF" (prominent).

**The queue** (`List`): one row per file, with

- a state icon;
- the file name;
- the sub-line ("En cola", "{motor} · 0:42", "No se ha subido: ya estaba", "Falló en el paso «Extraer» · 1:10",
  "2 nóminas · 1:31");
- a four-step indicator Enviar · Leer · Extraer · Comprobar. The current step pulses (`.symbolEffect(.pulse)`), and a
  failed step is red;
- the live activity text from AI.md's progress (the web's wording).

When a file is finished:

- chips "Marzo 2026 · cuadra" that open the payslip;
- or the error, with a `DisclosureGroup` "Ver la respuesta de la IA" and the actions "Reintentar" and "Reintentar
  con…" (a menu of engines).

A PDF waiting or being read has an ✕, «Cancelar», until it reaches «Comprobar»: it stops reading it, stores nothing
of it, and takes it off the list (the web's dialog has the same ✕).

The upload keeps going when the sheet closes, with the bottom accessory showing progress. On iOS the work runs in a
`BGContinuedProcessingTask` (iOS 26) so it can finish in the background, with the system's progress UI.

Finishing while the sheet is closed shows a banner "N nóminas leídas de M PDF", with "Ver detalles", and posts a local
notification if the app is in the background.

Footers:

- while reading: "Puedes cerrar: sigue en segundo plano." / "Cerrar";
- when finished: "Subir más", "Reintentar N" and "Hecho".

### Desglose (`desglose.vue`)

- Four stat cards:
  - Acciones ESPP, with "Hoy valen …" when there's a ticker;
  - RSU devengadas;
  - Cotiza la empresa ("Lo paga aparte: no sale de tu sueldo");
  - Plan de pensiones ("Aportación de la empresa").
- **Reparto del bruto:** a donut (`SectorMark` with `innerRadius: .ratio(0.62)`, `angularInset: 1`) with "Bruto" and
  the total in the centre (`chartBackground`), and the legend list below.
- **Todos los conceptos de 2026:**
  - `.searchable` ("Buscar concepto") and a segmented Todos / Devengos / Deducciones;
  - iPhone rows show "+€" or "−€" and "{grupo} · N meses";
  - Mac and iPad use a sortable `Table` (Concepto, Grupo, Devengo, Deducción, Meses);
  - empty search: `ContentUnavailableView.search`.

### Cuentas, Movimientos, Análisis, Inversiones (`cuentas.vue`, `movimientos.vue`, `analisis.vue`, `inversiones.vue`)

`App/Cuentas/`. Amounts are minor units with their currency (`MoneyText`, `fmtMoney`); a bank's text is shown as
`Text(verbatim:)`, never as markup.

- **Cuentas:** Patrimonio, Tienes and Debes (`netWorth`, with the server's euro rates in server mode), the bank
  connections and their health ("Permiso caducado", "Error al leer", "Leyendo…", "Caduca en N d", "Al día", with
  "Renovar"), a notice for each card statement stored the wrong way round (`BackwardsImports`: «Darles la vuelta»
  turns it round, `/api/transactions/flip`), then the accounts by type. A card the server has seen paid (`repay`) says
  its next charge (`nextCharge`): "Próximo cargo ≈ X hacia el D en <cuenta>" on the card, "Cargo previsto de
  <tarjeta> ≈ −X hacia el D" on the account that pays it. A row's menu: Editar (a bank's account: its name for you and
  its type; a card or loan's balance turns negative), Importar extracto, Ocultar en movimientos, Archivar, Borrar
  (manual accounts). Tapping an account (here, on Inicio's «Cuentas», or a portfolio in Inversiones) opens its
  page (`AccountDetail`, `AppModel.openAccount`): a sheet on iPhone and iPad, the inspector beside the screen on the Mac.
  It has the balance, what came in and went out in the last 12 months and month by month, a brokerage account's
  portfolio and holdings (the server's), its movements by month, and «Editar». The + menu: Añadir una cuenta, Importar extracto and, with a server that has Enable
  Banking, Conectar un banco (the bank's login opens in the browser; read-only).
- **Movimientos:** by month, `.searchable` over concept, payee and note, and the payee's profile name or website
  («carrefour» finds «CARREF AUGUSTA»), the accounts as compact liquid glass pills scrolling edge to edge (all on to start with; a tap takes one out, a long press shows only it), and in the toolbar, beside the filter menu (in or out, category, each with its icon), «Periodo» (Todo · Año · Mes · Semana · Día; other than Todo, a ‹ period › row under the pills, and a swipe across the list moves to the one before or after) and «Calendario» (a month, each day with what was spent on it and shaded by it; a day moves the period there), the totals of what's shown (money between the user's own accounts apart, «Entre tus cuentas»). A
  movement opens its page (`TxnDetailView`: its editor, how it got its category, with a server the recurring payment
  its payee is (`TxnRecurringCard`: how often and the next, «Cambiar», what it has cost in all and a bar for each payment,
  this one in full colour; for a payment out that is none, «Marcar como periódico» opens `RecurringFromMove` for it, its
  earlier payments of that price counting too), its payee's history, and «Preguntar a la IA»: three questions to start
  from or one's own, asked in a new conversation after a line saying what the movement is, the bank's text without IBAN,
  DNI or NAF; a payee's page has it too); a long press
  has Categoría (with «Nueva categoría…»), its payee's page and «Seleccionar varios», to file many at once.
- **The user's own categories** (`Categories.swift`): the main category and the secondary ones are dropdowns, on a
  movement and on a payee; the secondary one ticks several and stays open while it does (on iOS). Both end with
  «Nueva categoría…» (`CategoryEditor`: a name, an icon of `CATEGORY_ICONS`, a colour of `CATEGORY_COLORS`) and
  «Editar categorías…» (`CategoriesSheet`, also Ajustes › «Tus categorías»): rename, another icon or colour, delete.
  A rename keeps the id, so its movements stay in it. A category's colour tints its icon on movements, a movement's
  page and Análisis; the app's own and those without one use the accent.
- **Pagos periódicos** (`RecurringView`, `periodicos.vue`, from Inicio's «Próximos pagos» and Análisis): what they
  cost a month and a year, «Por cuenta» (what leaves each account a month, a bar each, the most first and those with
  no account last; a tap opens the account, on the web its movements), the next 90 days' (in the app by month, each
  month with its total, and each payment with its avatar, when (orange within two days) and the account it comes out
  of), month by month or year by year, and every one (a long press, or the web's
  menu: how often, «No es un pago periódico», «Como lo detecta la app»). «Calendario»: a month with what its recurring
  payments add up to under its name; each day says its own (shaded the more it is, like Movimientos' calendar), a grey
  dot where only something else went out; a day lists what's due and what went out, and any payment there can be
  marked as recurring (`GET/PUT /api/recurring`); under it, «Todos los del mes»: every recurring payment of the month
  by day, what was paid and what's still due, and their total; each has its avatar and opens its payee's page, which says whether its
  payments repeat and changes it («No es un pago periódico» too). The user's say is kept by payee (`merchantKey`) on their user. «+» (and «Añadir
  un pago periódico este día» under a day of the calendar) adds one by hand, like a subscription app: name, amount,
  how often, first charge, category, «Cuenta» (the one it comes out of; one found in the movements has its last charge's), website (its logo); it joins the totals, the history, the next ones and the
  calendar, marked «Lo añadiste tú», and tapping it opens the same editor, with «Borrar» (`PUT /api/recurring/own`).
  In the app, a new one can instead be «Elegir uno de tus movimientos» (`RecurringFromMove.swift`): a payment out of any
  account or card, searched as in Movimientos; then how often (guessed from its payee's payments of that price),
  «Contar los pagos anteriores iguales» (on to start with; off, it counts from that payment on) and «Otros importes del
  mismo comercio», a switch per price: on, it's the same payment at another price; off, like other purchases at that
  shop, it doesn't count (the rule's `amounts`, left out when every payment to it counts, so a later rise counts too).
  Its payee's page then says what counts («Solo los pagos de…», «Desde el…», «También…») and its «Cambiar» menu has
  «Es el mismo que…» (another recurring payment under another name joins it: `keys`), «Separar…», «Contar todos sus
  pagos» and «Contar también los de antes»; «Su precio» charts what it cost each time once its price has changed.
  The bell («Avisos de pagos», `RecurringReminders.swift`, `RecurringReminders.vue`) sets the reminders, the same on the
  web and every device (`PUT /api/recurring/reminders`): «Notificaciones en la app» and «Por email» (off when the server
  has no Mailgun), «Días antes» (2 to start with, 0 to 30), and «De qué pagos»: every one, those to come too, or «Solo
  los que elija», each with its switch. While they're on, a payment's menu (and the «Cambiar» menu on its payee's page)
  has «Avisarme». Each device schedules its own notifications from `upcoming` at 9:00 that many days before (the soonest
  60), again when the app comes to the front and after any change; title the payee, «Pago periódico», then when and
  how much (no amount with «Ocultar cifras»); tapping one opens Pagos periódicos on Inicio, the app closed or not. The server emails what's due once a day, never the same one twice.
- **Comercios y personas** (`Profiles.swift`, `PayeeAvatar.vue`, `PayeeProfileEditor.vue`): every movement shows its
  payee's profile, its clean name and picture (a contact's photo, a business's logo from logo.dev, a person's
  initials, else the category's icon), the bank's text below where it differs. The server's AI names the payees nobody
  named, once a launch (`POST /api/profiles/name`). Tapping the payee on a movement (or «Comercio o persona…» in the
  long press, «Editar» on their page) opens the editor: name, business or person, a business's website (with logo.dev's
  search), a person's contact («Elegir de tus contactos», on iPhone and Mac), «Volver a lo que pone el banco», and
  under them what it adds up to, its chart, its last 30 movements and «Preguntar a la IA». A
  payee's page gathers every payee with the same contact or website. Ajustes › Contactos: «Guardar en tu servidor»
  (on by default: a contact's name and a 96 px photo go to the server, so the web shows them) and «Emparejar con tus
  contactos» (a contact whose name words are all in the payee's, and only one). The site's footer credits Logo.dev.
- **Importar extracto:** a sheet: the files (one or several, up to 20, each read on its own), the account (or a new
  one) they all go into, then the preview of the one picked in their list (format, period, what's already there,
  warnings, the columns of a CSV, the account of a Norma 43 file, the first movements) and "Importar N". Into a new
  account, the first file makes it and the rest go into it; offline, several files only go into one that exists.
- **Análisis** and **Inversiones** show what the server works out (`/api/analysis`, `/api/investments`); on the
  device they say a server does it. Inversiones connects Trade Republic and reads a broker's PDFs through the server.

### Renta (`renta.vue`, `RentaWizard.vue`, `RentaSources.vue`)

1. **Hero:**
   - "Renta 2026 · campaña 2027 · estimación";
   - "Hacienda te devolverá unos" (green) or "Te tocará pagar unos" (red), then the amount, large;
   - the explanation line, and "Pagas un X % de media; tu último euro, un Y %.";
   - a breakdown card: Ya te retuvieron / Te corresponde pagar / A devolver or A pagar.
2. **Afina la estimación con la IA** (the wizard):
   - Before the first step: "Empezar".
   - A question card with:
     - the question (`.headline`) and its "why" (`.footnote`, secondary);
     - the options as capsule buttons in a flow layout;
     - a text field ("Importe en euros" with `.keyboardType(.decimalPad)` for number questions, otherwise "Tu
       respuesta…");
     - "Responder" and "No lo sé".
   - While working: "Pensando…" with a `ProgressView`.
   - When the questions are done: "He terminado las preguntas. ¿Algo más que deba saber?" with the input and "Añadir".
   - Below: the summary, the items list (label, kind badge, note, amount, and a remove button), and a
     `DisclosureGroup` "Lo que me has contado (N)".
   - "Empezar de nuevo" in the section's menu, confirmed with "¿Borrar tus respuestas y partidas de la renta 2026?".
3. **Tus datos de 2026:**
   - a `Form` with the 10 fields and their help lines from the web;
   - euro `TextField`s with `.monospacedDigit()`; two of them allow negatives;
   - edits are **local only**, as on the web, with "Restablecer" in the section header.
4. **Tramos del IRPF:** the table (`Grid` on iPhone, `Table` on Mac), with the active bracket highlighted in the
   accent colour at 12 % opacity.
5. **Estimación orientativa:** a `GroupBox` with the web's text.
6. **Normativa y fuentes:** the sources as `Link`s ("título ↗ · publisher · actualizada …") and a `DisclosureGroup`
   "Ver las N reglas que se aplican".

### Asistente (`asistente.vue`)

- **Layout.** A `ScrollView` of messages anchored to the bottom (`.defaultScrollAnchor(.bottom)`). The prompt bar is
  a floating **Liquid Glass** capsule (`.glassEffect(.regular.interactive(), in: .capsule)`) above the keyboard, with:
  - 📎 (`paperclip`): photos, files, or the camera on iOS;
  - the text field ("Pregunta sobre tus nóminas, acciones o divisas…", multi-line up to 6 lines; Return sends on the
    Mac, ⇧Return makes a new line);
  - send (`arrow.up.circle.fill`), which turns into stop (`stop.circle.fill`) while streaming.
- **Empty state:** "¿Qué quieres saber de tu dinero?" and the web's five suggestion buttons. The renta one uses
  `rentaYear`.
- **Messages:**
  - The user's are right-aligned bubbles in the accent colour.
  - The assistant's are plain full-width text rendered as Markdown with `AttributedString(markdown:)` for inline
    styles, plus a small block renderer for headings, lists, tables (`Grid`), code, ` ```chart ` (Swift Charts) and
    ` ```vue ` (the sandboxed web view in AI.md). Text streams in with a short opacity fade per chunk (none with
    Reduce Motion).
  - Context menu: Copiar, Compartir, Volver a generar.
- **Steps above each answer** (`AssistantSteps.vue`), as `DisclosureGroup`s:
  - context: "Tus N nóminas · {first} – {last}", expanded to links that open each payslip;
  - reasoning, which streams;
  - tool calls, with a spinner until their result arrives.
- **History.**
  - iPhone: a toolbar button (`clock.arrow.circlepath`) opens "Conversaciones" as a sheet: a list with swipe to delete
    and a "Nueva conversación" button.
  - iPad and Mac: the sidebar's "Conversaciones" section, with a context menu → Eliminar (confirm "¿Eliminar «t»? No
    se puede deshacer."). On the Mac it's a column beside the chat whose edge drags, not a split view.
  - "Nueva" (`square.and.pencil`) in the toolbar; on the Mac, over the list of conversations.
- **Engine.** The model or engine picker sits in the toolbar's `…` menu. The current engine shows in small text under
  the prompt bar ("Apple Intelligence · en tu iPhone").

### Tableros (`tableros.vue`)

- **Toolbar:** the board picker (`Menu` with the boards, newest first), "Nuevo", and a `…` menu with Renombrar and
  Eliminar tablero (confirm "¿Eliminar el tablero? «t» y sus widgets. No se puede deshacer.").
- **The board:** the title is editable inline. Widgets sit in a two-column `LazyVGrid` on iPad and Mac (a wide widget
  spans both) and one column on iPhone.
  - Each widget is a rounded card with its title and Markdown body.
  - Its `…` menu has "Rehacer con los datos de hoy", "Ancho" / "Estrecho" and "Eliminar" (banner with "Deshacer").
  - Widgets can be dragged to reorder: a native addition, kept in `WidgetRecord.order` / the widgets' array order.
- **Empty board:** "Un tablero a tu medida", the web's text, and its four suggestions.
- **The prompt bar:** the same glass capsule as the Asistente, with a segmented Tablero / Widget / Gráfico above it
  and the web's placeholders.

### Buscar (search tab, native)

One `.searchable` field (on the Mac, a field at the top of the page) over:

- payslips: by month name, type and concept;
- concepts: like Desglose, across all years;
- conversations: by title and text.

Results are grouped by kind and open the item. It's handy on the Mac with ⌘F.

### Ajustes

On iPhone it's a sheet from the account button. On iPad it's the sidebar's bottom button. On the Mac it's the
`Settings` scene, with tabs General, Datos, Inteligencia, Cuenta and Privacidad. It's a grouped `Form` in all three
places.

- **Datos:**
  - "Dónde se guardan tus datos": En este dispositivo (iCloud) or the server's URL, with "Cambiar…" (the moves in
    DATA_AND_SYNC.md);
  - the last sync time, and "Sincronizar ahora";
  - "N nóminas";
  - "Exportar copia" (JSON) and "Exportar CSV";
  - "Ver demo" / "Salir de la demo";
  - "Borrar todos mis datos" (device mode) or "Borrar los datos de este dispositivo" (server mode, cache only).
- **Inteligencia:**
  - the engine choice and its state ("Apple Intelligence: listo / descargándose / no disponible: motivo");
  - the PCC switch, and its daily quota when known;
  - the own AI's connection form;
  - "Usar tu IA cuando Apple no pueda";
  - "Componentes interactivos de la IA".
- **Cuenta** (server mode):
  - name, email and server;
  - "Cambiar contraseña" (Contraseña actual, Nueva contraseña, with "Se cerrarán tus otras sesiones.");
  - "Cerrar sesión";
  - **"Eliminar cuenta"** (red). It asks for the password, then a destructive confirmation saying everything that is
    deleted (SERVER_API.md).
  - Admins see "Configura el servidor en la web" with a link to `{url}/setup`. Server setup stays on the web.
- **Privacidad:**
  - "Ocultar cifras" ("Difumina los importes, para mirar en público");
  - "Bloquear con Face ID";
  - "Qué se envía y a dónde" (the privacy table in AI.md, as text).
- **General:**
  - Apariencia: Sistema / Claro / Oscuro (`preferredColorScheme`);
  - the company's ticker;
  - Acerca de: version, a link to the project, licences.

## Ocultar cifras

When on:

- every amount view (`AmountText`) applies `.blur(radius: 6)` plus `.privacySensitive()`, and reads "Importe oculto"
  to VoiceOver;
- chart axes showing amounts are hidden, and tooltips are blurred;
- the assistant's text and the chat titles are blurred too, as on the web.

The toolbar eye button and ⇧⌘H on the Mac toggle it. `.privacySensitive()` also hides amounts in widgets on the lock
screen.

## Icons: Lucide → SF Symbols

The web and the card AI use Lucide names. `LucideSymbols.swift` maps them, and falls back to `square.grid.2x2`.

| Lucide | SF Symbol | Lucide | SF Symbol |
|---|---|---|---|
| house | `house` | banknote | `banknote` |
| receipt-text | `doc.text` | wallet | `wallet.bifold` |
| chart-pie | `chart.pie` | receipt | `receipt` |
| landmark | `building.columns` | percent | `percent` |
| sparkles | `sparkles` | scale | `scalemass` |
| layout-grid | `square.grid.2x2` | trending-up | `chart.line.uptrend.xyaxis` |
| settings | `gearshape` | trending-down | `chart.line.downtrend.xyaxis` |
| upload / file-up | `square.and.arrow.up` / `doc.badge.arrow.up` | piggy-bank | `banknote.fill` (no piggy bank in SF Symbols) |
| download | `arrow.down.circle` | calendar | `calendar` |
| circle-alert | `exclamationmark.circle` | chart-line | `chart.xyaxis.line` |
| check | `checkmark` | gauge | `gauge.with.dots.needle.33percent` |
| hard-drive | `internaldrive` | coins | `dollarsign.circle` |
| log-out | `rectangle.portrait.and.arrow.right` | briefcase | `briefcase` |
| moon / sun | `moon` / `sun.max` | heart-pulse | `heart.text.square` |
| flask-conical | `flask` | shield | `shield` |

Grep `app/` and the AI's icon list in `CARD_PROMPT` for any name not in the table. Check every symbol with SF
Symbols 7 for availability on iOS/macOS 26.

## Platform features

| Feature | iPhone | iPad | Mac |
|---|---|---|---|
| Add PDFs | `.fileImporter`, Files, the share sheet (Share Extension: several PDFs or CSVs, each a payslip, statement, broker statement or work document, with its account; DATA_AND_SYNC.md), VisionKit scan | same, plus drag & drop anywhere | ⌘O, drag & drop onto the window or the Dock icon, Services |
| View PDF | Quick Look | Quick Look | Quick Look (Space), or the default app |
| Shortcuts | — | hardware keyboard (below) | menus (below) |
| Windows | one | multiple scenes | multiple windows; payslip windows |
| Widgets (M9) | "Líquido del mes", "Renta estimada", "Este año" | same | Notification Center widgets |
| App Intents (M9) | "Subir nómina", "¿Cuánto he cobrado en {año}?", "Abrir la última nómina", Spotlight entities for payslips | same | same |
| Background reading | `BGContinuedProcessingTask` | same | keeps running while the app is open |

**Mac menus:**

- File: Subir nóminas… ⌘O, Importar copia JSON… ⇧⌘O, Importar extracto…, Exportar › CSV / JSON, Nueva conversación ⌘N,
  Nuevo tablero ⇧⌘N.
- View: Ocultar cifras ⇧⌘H, Ejercicio anterior ⌘[, Ejercicio siguiente ⌘], Sincronizar ahora ⇧⌘R.
- Ir: every section, in the sidebar's order: Inicio ⌘1, Movimientos ⌘2, Análisis ⌘3, Sueldo ⌘4, Asistente ⌘5.
- Payslip: Anterior ⌘↑, Siguiente ⌘↓, Releer ⌘R, Mostrar PDF ⌘Y.

The same `.keyboardShortcut`s work on iPad.

**The Mac's layout** is built from cards on a grey canvas, not the iPhone's screens made bigger:

- Cards (`cardStyle()`, FinanceUI) are white on the light canvas, a lighter grey on the dark one, with a hairline
  border; a card inside a card becomes a tinted panel (`insideCard`). `cardPanel()` holds a list or a table edge to edge.
- Every scrolling page sits in a column (`pageColumn`, App/Shell/Layout.swift) whose edges drag to make it wider or
  narrower; the width is kept per screen, and a double click on an edge puts it back.
- Figures go first, as tiles (`Tile`, `CardRow`): Inicio (patrimonio, este mes, sueldo, renta, then the latest
  movements beside the coming payments and the accounts), Cuentas (patrimonio, tienes, debes, then a card per kind of
  account), Nóminas (bruto, deducciones, líquido, estado over the table).
- Movimientos is a split, as in Mail: the list by month on the left, the movement picked on the right in a card; with
  several picked, what they add up to and «Categoría para N»; with none, what the list adds up to. The divider drags
  (double click resets).
- Forms go in columns: Renta's figures two or three across, each box at the bottom of its cell so a row lines up; the
  brackets beside the notes. Desglose puts the split beside the concepts.
- Switching sections draws nothing new (MacRootView). Every section opened stays, hidden, in `SectionStack`, which
  sizes and places them by the one showing; a ZStack measured them all on each switch. Each section is:
  - made from its tab alone (`SectionScreen`), so the window's body, which runs on every switch, doesn't make the
    screens again (one with an `@AppStorage` would count as changed and update whole);
  - in a compositing group, so hiding it changes one opacity instead of moving each of its AppKit views (a table's, a
    menu's, a field's) to the window again;
  - kept out of the window while hidden: its title, toolbar items and tasks go through `sectionTitle`,
    `sectionToolbar` and `sectionTask` (`EnvironmentValues.section`), which on the Mac act only while it shows;
  - kept out of the keyboard's way while hidden: its AppKit views are still in the window at opacity 0, so
    `HiddenFocusGuard` moves the focus on when Tab or ⇧Tab lands in one, and lets go of a field or list whose section
    ⌘1…⌘5 or a menu hides (a click on the sidebar takes the focus anyway). `.disabled` doesn't do it: it leaves
    lists and tables in Tab's way and costs 10–40 ms a switch.
- No AppKit split inside a section: an inspector or a `NavigationSplitView` in the compositing group lays out at the
  window's corner. The window's inspector shows an account or Nóminas' payslip; Asistente puts its conversations
  beside the chat in an `HStack` with a `ResizeHandle`.
- The window's toolbar is the same on every section: the demo menu, «Ocultar cifras» and «Añadir», and the year on
  Sueldo, Nóminas, Desglose and Renta. Adding or removing an item or a search field makes AppKit lay the toolbar out
  again, so a section's own controls sit in its page: Movimientos' search, Periodo, Calendario and Filtrar over its
  list; Nóminas' search and Exportar over its table; Buscar's field; Análisis' period; Inversiones' «Añadir»;
  Tableros' boards, «Nuevo» and its menu; Asistente's «Nueva conversación» over its list.
- Each toolbar item is its own `ToolbarItem`: a `ToolbarItemGroup` is remade every time the window draws. Never give
  one an `id:`: with fixed ids, switching quickly made AppKit insert an item twice and crash.
- A model write that changes nothing is skipped (`if c != userCategories { … }`): every section kept observes it.
- Debug builds take `-FBCycleTabs YES` (with `-FBDemo YES -ApplePersistenceIgnoreState YES`): they switch through every
  section and print, per switch, how long the main thread works, its CPU time and the instructions run.
  `-FBCycleOnly a,b`, `-FBCycleRounds n` and `-FBCycleWarm YES` (open everything first) narrow it. On a Release
  build with `DEBUG` set, going back to a section takes 40–55 ms, even on a busy machine; to Sueldo from a section
  without the year, 80–95, since the year comes into the toolbar. A first visit builds the section: 150–390 ms.

## Accessibility

- **Dynamic Type** up to AX5. Rows that put a label and an amount side by side switch to a vertical stack at
  accessibility sizes (`ViewThatFits`, or `@Environment(\.dynamicTypeSize).isAccessibilitySize`). Use `@ScaledMetric`
  for fixed sizes (chart heights, tiles).
- **VoiceOver:**
  - Amounts read as Spanish currency ("2.853,17 euros"): set `.accessibilityLabel` from the number, not the formatted
    text with its NBSP.
  - Every chart gets an `AXChartDescriptor` (Audio Graphs) and a summary label ("Bruto 2026: 46.176 €, el mayor en
    marzo").
  - Status badges speak "Cuadra" / "Revisar".
- **Colour is never the only signal:** status has an icon and a word; gains and losses have a sign and an arrow.
- **Reduce Motion:** no numeric transitions, fades or pulses. **Reduce Transparency:** the system handles glass;
  custom glass uses `.glassEffect` only, so it adapts too.
- **Targets** of at least 44 × 44 pt on iOS. Every icon-only button gets a label (`Label` + `.labelStyle(.iconOnly)`)
  and a `.help` tooltip on the Mac.

## SwiftUI previews and screenshots

Every screen has `#Preview`s with `DemoStore` in light and dark, at `.large` and `.accessibility3` type sizes, and with
"Ocultar cifras" on. The App Store screenshots come from the same demo data, so no real payslip is ever shown.
