# FinanceAI: Apple Intelligence, the server's AI, or the user's own

The web app sends every AI task to one place: the server's LiteLLM gateway, or (lite) the user's own endpoint. The
native app has four **engines** and picks one per task. This document says what each engine can do, how the app
chooses, and how each AI feature (reading payslips, the Asistente, the renta wizard, cards, dashboards) works on
each engine with the **same prompts and the same checks** as the server.

Facts about Apple's frameworks below were checked against developer.apple.com on 2026-12-15. Links are at the end
of each section. Anything marked *unconfirmed* was not in Apple's documentation at that date: check it again before
relying on it.

## The engines

| Engine | Where it runs | Context | Needs | Data that leaves the device |
|---|---|---|---|---|
| `AppleOnDevice` | `SystemLanguageModel.default` (Foundation Models) | 4K tokens on AFM 2 and on AFM 3 before 27.2; 8K on AFM 3 from 27.2 on A17 Pro/M2 and later; 8K on AFM 3 Core Advanced | iOS/macOS 26+, Apple Intelligence on, model downloaded | Nothing |
| `ApplePrivateCloud` | `PrivateCloudComputeLanguageModel` (AFM 3 Cloud) | 32K, reasoning `.light`/`.moderate`/`.deep` | iOS/macOS **27**+, the managed entitlement, network | The prompt, to Apple's Private Cloud Compute (not stored, not visible to Apple) |
| `ServerAI` | The FinBites server's LiteLLM (`/api/native/v1/*`) | The server model's | Server mode, and a server with AI (`info.ai.server`) | The PDF and data, to the user's own server (which already has them) |
| `CustomEndpoint` | Any OpenAI-compatible API (OpenAI, OpenRouter, Ollama, LM Studio, LiteLLM) or Anthropic's Messages API | The model's | A URL, a key, a model | The prompt, redacted text, and attachments, to that provider |

Not ported from the web: **ChatGPT plan** sign-in (OAuth that only works on `localhost`) and **IBM Bob** (needs a local
bridge). Someone who uses them on the web uses an OpenAI or Anthropic key here.

All four conform to one protocol in `Packages/FinanceAI`:

```swift
public protocol AIEngine: Sendable {
  var id: EngineID { get }                       // .appleOnDevice, .applePrivateCloud, .server, .custom
  var displayName: String { get }               // "Apple Intelligence", "IA de tu servidor", "Claude (Anthropic)"…
  func availability() async -> EngineAvailability   // .ready / .unavailable(reason: LocalizedStringResource)
  var contextTokens: Int { get async }          // the budget routing uses
  func tokenCount(_ text: String) async -> Int  // exact where the API gives it, else an estimate (below)

  /// One complete answer (payslip reading, renta step, card). `schema`: guided generation where the engine has it.
  func complete(_ request: AIRequest) async throws -> AIAnswer
  /// A streamed answer with tools (Asistente, dashboards). Cancelled with the Task.
  func stream(_ request: AIRequest) -> AsyncThrowingStream<AIEvent, Error>
}

public enum AIEvent: Sendable { case token(String), reasoning(String), done(model: String) }
```

The Asistente doesn't go through `stream`: it has its own entry point, because it needs the user's data and the app's
stores (Ask.swift):

```swift
public func ask(_ input: AskInput, on engine: any AIEngine, tools: AskTools) -> AsyncThrowingStream<AskEvent, Error>

public enum AskEvent: Sendable, Equatable {      // the same events as the server's ask stream (SERVER_API.md)
  case reasoning(String)
  case tool(id: String, name: String, args: JSONValue, result: JSONValue?)   // when it starts, then with its result
  case token(String)
  case renta(TaxProfile)                         // guardar_renta (or the device's renta) saved a profile
  case memories([Memory])                        // guardar_memoria changed the memories: the whole list
  case done(model: String)
}
public struct AskInput {   // who, messages (the question last), payslips, profiles, memories, company: Quote?, mode, today
}
public struct AskTools {   // what FinanceAI can't import: the app wires FinanceServer's MarketClient and its stores
  var quote: @Sendable (String, String, String?, String?) async throws -> Quote   // symbol, interval, from, to
  var search: @Sendable (String) async throws -> JSONValue                        // [{symbol, name, exchange, type}]
  var saveProfile: @Sendable (TaxProfile) async throws -> Void
  var changeMemory: @Sendable (MemoryChange) async throws -> [Memory]             // returns every memory
}
```

`ServerAI` implements `stream` by reading the server's SSE (`POST /api/native/v1/ask`): the server runs the tools.
`ask` runs them in the app for `CustomEndpoint`, `AppleOnDevice` and PCC (the `ToolRunner` actor holds their code,
for all three); any other engine gets the full prompt through `stream`. PCC gets the full prompt with the device's tool
adapters (`ApplePrivateCloud.ask`). Every one of the three also gets `movimientos` when the app has movements
(`AskInput.movements`, not those of hidden accounts): what was spent and earned by year, payee and category, a payee
found by its profile's name too («Carrefour» for «CARREF AUGUSTA»). The server's assistant reads the same with its
MCP tools (`server/utils/mcp.ts` `accountTools`).

Answers link the movements and accounts they show with the web's paths, `/movimiento/<id>` and
`/movimientos?account=<id>`: the server's tools give the assistant their ids (`ACCOUNTS_RULE`), and so does
`movimientos` for PCC and your own AI (`MovementsTool.linkedRule`; not the device's model, short of room). The app
opens them on the tab's stack (`TabStack`, `ChatLink`), and a table row holding one opens it from any cell, on the web
too (AiMarkdown.vue).

### Token counts

- Apple: `SystemLanguageModel.tokenCount(for:)` (iOS/macOS **26.4+**, which is why 26.4 is the app's minimum) and
  `contextSize`.
- Others: estimate as `utf8.count / 3.2` for Spanish text with JSON. Over-estimating is safe; under-estimating gives a
  context error that the router has to catch anyway (below).
- Keep a **reserve for the answer**: 1,500 tokens for a payslip reading, 1,200 for a renta step, 400 for a card,
  2,000 for a chat answer.

## Choosing an engine

### In onboarding and Ajustes

The onboarding's AI step (DESIGN.md) offers, in this order, only what can work on this device and mode:

1. **Apple Intelligence**: "En tu iPhone, privado. Si hace falta, con Private Cloud Compute de Apple." Shown when
   `SystemLanguageModel.default.availability` is `.available`, or `.unavailable(.modelNotReady)` (say it is
   downloading). For `.appleIntelligenceNotEnabled` show the option disabled with "Activa Apple Intelligence en
   Ajustes". Hide it for `.deviceNotEligible`.
2. **La IA de tu servidor**: server mode only, when `info.ai.server` is true.
3. **Tu propia IA**: provider (OpenAI-compatible / Anthropic), URL (optional for OpenAI and Anthropic), key, then
   "Probar conexión" (`GET {url}/models`; Anthropic `/models?limit=1000` with `x-api-key` and
   `anthropic-version: 2023-06-01`) and a model picker, default first. Same as the web's AiForm.
4. **Sin IA por ahora**: the app works without AI (import a JSON copy, see the numbers); every AI button then says
   "Elige una IA en Ajustes".

Ajustes › Inteligencia shows the same choice later, plus two switches when Apple Intelligence is chosen:
"Usar Private Cloud Compute cuando haga falta" (on by default where available) and, if a custom endpoint is also
configured, "Usar tu IA cuando Apple no pueda" (off by default: it sends data to a third party).

Persist the choice as `AIPreferences` in `UserDefaults` (synced through `NSUbiquitousKeyValueStore` in device
mode). The custom endpoint's key goes in the Keychain: service `financeBites.ai`, account = URL,
`kSecAttrSynchronizable = true` so it follows the user through iCloud Keychain.
`NSUbiquitousKeyValueStore` must never hold the key: Apple says not to put sensitive data there.

### Per task: the router

`AIRouter.engine(for task: AITask, size: Int) async throws -> AIEngine` runs this:

1. Take the engines the user allowed, in their order: PCC first (if Apple is chosen and the switch is on), then the
   primary choice (the device's model when PCC can't), then the custom endpoint (if its switch is on).
2. Skip engines that aren't `.ready`, and engines that can't do the task (the table below).
3. Pick the first whose `contextTokens` holds `size + reserve`. `size` comes from `tokenCount`.
4. None fits: for payslips, try the **chunked** reading on the on-device model (below); for the Asistente and
   dashboards, the on-device model too, with its compact prompt and retrieval tools (`size` is the full prompt's, so
   PCC or the custom endpoint still win when they hold it). Otherwise throw `AIError.tooBig(suggestion:)`. The UI
   says what would work ("Esto necesita más contexto del que tiene el modelo de tu iPhone. Activa Private Cloud
   Compute o elige tu propia IA en Ajustes.").

When the engine fails mid-task with a context error (`exceededContextWindowSize` on 26,
`LanguageModelError.contextSizeExceeded` on 27), or PCC can't answer (no network, its daily quota, the service down;
not a reading that doesn't add up), `AIRouter.fallback` moves to the next engine once: payslips, the Asistente (if
nothing was said yet), cards and renta steps. Never switch silently
**from Apple to a third party**: that needs the switch on.

| Task | AppleOnDevice | ApplePrivateCloud | ServerAI | CustomEndpoint |
|---|---|---|---|---|
| Read a text PDF payslip | Yes, 1 page at a time, chunked if needed | Yes | Yes (server reads it) | Yes |
| Read a scanned PDF | Yes, after Vision OCR | Yes, after Vision OCR | Yes (the server sends the PDF to its model) | Yes, after Vision OCR |
| Split a long PDF into payslips | Yes (start/end of each page) | Yes | Yes | Yes |
| Renta wizard step | Compact context (below) | Yes | Yes (`/renta/wizard`) | Yes |
| Card from a prompt | Yes | Yes | Yes (`/cards/ai`) | Yes |
| Asistente | Retrieval tools, short answers | Yes, full prompt up to ~25 payslips, retrieval beyond | Yes (`/ask`) | Yes, full prompt |
| Dashboards | Widgets one at a time | Yes | Yes (`/ask` mode) | Yes |
| Image attachments | iOS/macOS 27 (`Attachment`) | 27 | If the server's model takes images | If the model takes images |

## Reading a payslip

The server's pipeline (`server/utils/payslips.ts › extractPayslips`) is the reference. The app runs the same steps
whenever it reads the PDF itself, that is on every engine except `ServerAI`:

```
PDF ─▶ layout text per page ─▶ redactIds ─▶ scanned? ─▶ (split if > 6 pages) ─▶ read each part ─▶ clean + check ─▶ retry once ─▶ store
            PDFKit             FinanceCore     Vision OCR      PAYSLIP_SPLIT        engine          FinanceCore     PAYSLIP_RETRY
```

Then:

- **Server mode** posts the PDF with the readings (`POST /api/native/v1/payslips`, multipart `file` + `readings`).
  The server re-runs `clean` and `check`, so its status wins.
- **Device mode** stores them locally (DATA_AND_SYNC.md).

With `ServerAI` the app only uploads the PDF (no `readings`) and shows the server's progress events.

### 1. Layout text (PDFKit)

Port `layoutPages`: for each `PDFPage`, rebuild rows and columns so the model can see which column an amount is in.

- Words and their boxes: walk `page.string` by index with `page.characterBounds(at:)`, or use
  `page.selection(for: page.bounds(for: .mediaBox))?.selectionsByLine()` and split each line into runs at gaps. Use
  the page's coordinate space (72 dpi, origin bottom-left) and apply `page.rotation`.
- Group into rows when the y of two runs differs by less than `0.4 ×` the font size. Sort rows top to bottom.
- Inside a row, sort cells by x. A gap smaller than the font size joins the piece to the previous one (with a space if
  the gap is more than `0.15 ×` the font size). A larger gap pads the line with spaces to column `round(x / 4)`.
- Vertical text (margin notes) goes after the page. Prefix every page with `--- Página n ---`.

PDFKit's glyph boxes differ slightly from pdf.js's, so `extraction.json` is checked structurally (PARITY.md). Run
`sample-payslip.pdf` through it in a test.

### 2. Redaction and scanned PDFs

- `redactIds` (exact port, fixture `extraction.json`) replaces IBAN, DNI/NIE and NAF before any text leaves the app,
  whatever the engine.
- `scanned` means less than 80 characters once page headers and whitespace are removed. The web then sends the whole
  PDF, unredacted, to the model. **The app does better.** It runs Vision's `RecognizeDocumentsRequest` (iOS/macOS 26)
  on each page rendered at 300 dpi, then:
  - rebuilds the rows from the recognised lines' bounding boxes with the same row and column rules;
  - runs `redactIds`;
  - reads it like a text PDF.

  A scan's text never leaves the device unredacted. Only `ServerAI` sends the PDF itself, and it already lives on
  that server.
- On iOS also offer **Escanear nómina** (VisionKit `VNDocumentCameraViewController`). It makes a PDF that goes
  through the same path.

### 3. Splitting long PDFs

Past 6 pages, ask which pages make each payslip with `PAYSLIP_SPLIT_PROMPT` (from `prompts.json`). The user message
is each page's first 20 and last 8 lines (`brief`), the whole thing cut at 60,000 characters. On the on-device model,
send fewer lines per page (first 8, last 4) until it fits.

- Parse the answer with `pageRanges` (exact port). An empty result reads the whole document as one part.
- Read the parts 3 at a time on remote engines, **one at a time on the device** (a session handles one request; a
  second gives `concurrentRequests`).

### 4. Reading: one call, guided where possible

`CustomEndpoint` and `ApplePrivateCloud` get **exactly** the server's prompt:

- system = `PAYSLIP_PROMPT(payslipExample(example))`, where `example` is the latest payslip with status `ok`;
- user = the part's text, cut at 60,000 characters;
- on `CustomEndpoint` the answer is parsed with `readAnswer`, with temperature 0 where the provider allows it (not
  Anthropic models that refuse it) and `maxTokens` 16,000.

`prompts.json` keys `payslip.*` check the prompt character for character.

Both Apple engines use **guided generation**, so the answer is always well-formed. PCC keeps the full prompt (its
format paragraph is redundant there but harmless). The on-device model gets a compact prompt (below).

```swift
@Generable(description: "Una nómina española")
struct PayslipReading {
  @Guide(description: "Año del periodo liquidado") var year: Int
  @Guide(description: "Mes del periodo liquidado, 1 a 12", .range(1...12)) var month: Int
  @Guide(description: "Ordinaria, Paga extra, Atrasos…") var kind: String
  @Guide(description: "Cada concepto que suma a los totales", .maximumCount(200)) var items: [ReadingLine]
  @Guide(.maximumCount(50)) var employer: [EmployerReading]
  var gross: Double; var ded: Double; var net: Double; var rate: Double
  var ssbase: Double; var ssacc: Double; var taxbaseacc: Double; var taxacc: Double; var pensionMonthly: Double
}
@Generable struct ReadingLine { var concept: String; var earning: Double; var deduction: Double; var tag: ReadingTag }
@Generable enum ReadingTag { case fixed, variable, prior, arrears, kind, shares, allowance, tax, other, ss, advance }
@Generable struct PayslipAnswer { @Guide(.maximumCount(12)) var payslips: [PayslipReading] }
```

- On device, the system prompt is `PayslipPrompts.compactSystem(example:)`: the server's rules without the JSON
  format paragraph, which the schema replaces. Measured with `tokenCount`: 1,218 tokens for the full prompt, 1,070
  for the compact one (about 12 % shorter, not the 30 % first hoped). The 900-token target can't be met without
  changing the rules, so `ReaderTests` records it as a known issue and checks instead that prompt + schema + the
  1,500-token answer still leave room for a page in 4K.
- Convert the result to `JSONValue` and run it through the same `clean`. The schema can't promise the totals add up;
  `check` does.

**Fitting the on-device model.** A one-page payslip's layout text is roughly 1,500–3,000 tokens, the compact prompt
about 900, and the answer up to 1,500. That's over 4K and close to 8K, so:

1. Compact the layout text: join a row's cells with ` | ` instead of padding them with spaces, and prefix each numeric
   cell with its column (`@37 1.708,40`), so the model still sees which column an amount is in. Keep the full layout
   for remote engines. Compare the two on the fixture and on real payslips, and keep the compact one only if it reads
   as well.
   **Tried and dropped:** it was no shorter (314 tokens against 310), and the model read `@118 2.853,17` as
   1,182,853.17. The device gets the normal layout.
2. Leave out the example when it doesn't fit. With an earlier payslip as example the instructions reach about 1,500
   tokens and the model can loop to the context limit, so a context overflow retries once without the example.
3. Still too big (always on 4K devices): read in **chunks**.
   - Pass 1, `PayslipHeader`: the first 15 and last 15 rows → period, kind, totals, rate, bases, accumulated values.
   - Pass 2, `[ReadingLine]` for each block of about 25 body rows, with the column header rows repeated on top.
   - Put them together, then `clean` + `check`.

Each of those calls fits in 4K. They are slower (3 to 6 calls a page) but stay private.

### 5. Checking and the retry

- Before that, a payslip that doesn't add up gets its columns put right from the layout text it was read from
  (`fixColumns`, app only): each item takes its amounts from its own row, by the columns the total devengado and the
  total a deducir end in, and an item a column is over by exactly (a breakdown counted twice) goes. Apple's models
  read names better than columns: they put a "(Cotización)" earning under deductions. Kept only if it then adds up.
- If `readAnswer` (or `clean` on the guided output) reports problems (`check` texts, a bad period), ask once more,
  as the server does.
  - Remote engines: the conversation + `PAYSLIP_RETRY(problems)`.
  - On-device: a new session with the compact prompt + the problems + "Vuelve a leer…" (the old answer doesn't fit).
- Keep the better reading: the retry wins only if it reads at least as many payslips with fewer problems.
- If neither adds up and PCC or the custom endpoint is allowed, the router may try one of them once, saying so in the
  progress text ("Lo intento con Private Cloud Compute…").
- Otherwise store it with status `review`. The UI already explains "No cuenta como fiable hasta que cuadre", and the
  user can "Releer" with another engine.

### 6. Progress

Drive the same `ReadingProgress` (`Progress` in `payroll.ts`): `stage` (`upload`/`text`/`ai`/`check`), `pages`,
`split`, `parts`, `read`, `retry`. The upload UI's four steps (Enviar, Leer, Extraer, Comprobar) and their texts are
in DESIGN.md. With `ServerAI` the same values arrive as SSE `step` events. In Swift, `split` is 1 or 0 (the web
sends true or false), `retry` is the number of problems with their texts in `problems`, and the server's `save`
stage maps to `.check`.

### Duplicates

Before reading, compute the PDF's SHA-256.

- Server mode: the server answers 409 when it already has that file (`assertNewPdf`).
- Device mode: look it up locally first and skip with "Este PDF ya está subido".

After reading, match each reading against existing payslips with `sameSlip`/`readingFor` (FinanceCore). An existing
payslip without a PDF gets this one attached; one with a different PDF is skipped with "{periodo} ya tiene PDF".

## The Asistente

### Requests

The conversation is at most the last 20 turns, as `askTurns` (server/utils/ask.ts) makes it:

- past 20, the oldest go 6 at a time, so the conversation's start (cached by the provider) stays the same for a few
  questions; it never starts with an answer;
- each turn is cut at 8,000 characters;
- earlier answers go back without their ` ```vue ` blocks (`pastAnswer`), all but the latest one;
- files go only with the latest 3 questions; older ones are named, not sent (`recentFiles` in shared/utils/chat.ts,
  `withFiles` in server/utils/chats.ts).

Each question can carry up to 10 files:

- images: long side ≤ 1,568 px, JPEG 0.85;
- PDFs: PDFKit text, at most 50,000 characters;
- text files: at most 50,000 characters.

The extra system text for dashboards is `ASK_MODES.dashboard` / `.widget`.

### On `ServerAI`

`POST /api/native/v1/ask` with `{ messages, model, mode?, ticker? }`. Map the SSE events to `AIEvent` (SERVER_API.md
has the table). The server has the payslips; the app sends only the conversation.

### On `CustomEndpoint` and `ApplePrivateCloud`: the full prompt

Port `llmStream`'s tool loop as `ToolRunner`:

- System prompt: `askSystem` (exact port, fixture `ask.*`) with the user's payslips, the company quote if there's a
  ticker, the memories, the renta profiles and the mode. It returns three text parts, from the most to the least
  stable: instructions and data (`cache: true`), the memories and renta profiles, then today's date, the company's
  shares and the mode. Where a provider takes one system text, join them with a blank line.
- Tools: `buscar_valor`, `cotizacion`, `normativa_renta`, `guardar_renta`, `guardar_memoria`. Their schemas are in
  `prompts.json › tools`. Their code:
  - `MarketClient`: Yahoo, below.
  - `normativa_renta`: `lawFor` + `lawText` from FinanceCore. The model gets the result without `fuentes` (the text
    ends with the same list); the `.tool` event keeps them for the links.
  - `guardar_renta`: `mergeProfile`, then save, then emit `.renta`.
  - `guardar_memoria`: `mergeMemory`, then save, then emit `.memories` (fixture `prompts.memory`).
- Up to 6 tool rounds. Each round streams text, and collects tool calls. Then:
  - emit `.tool` without a result;
  - run the tools, those of one round concurrently;
  - emit `.tool` again with the result (as `brief` does: arrays over 20 items become "N elementos", strings over
    2,000 characters "N caracteres");
  - send the results back.
- Wire formats:
  - OpenAI-compatible: `POST {url}/chat/completions` with `stream: true`, `tools: [{type:"function",function:{…}}]`.
    Read `choices[0].delta.content`, `delta.tool_calls[i]` (accumulate `function.arguments` by index), and
    reasoning from `delta.reasoning_content` or `delta.reasoning`. Send results as
    `{role:"tool", tool_call_id, content}` after an assistant message with the `tool_calls`. Only to `api.openai.com`,
    also send `prompt_cache_key`: `"fb-"` + the first 32 hex digits of the SHA-256 of the cached part.
  - Anthropic: `POST {url}/messages`, `anthropic-version: 2023-06-01`, `x-api-key`, `max_tokens` 8,192, `system` on
    its own, `tools: [{name, description, input_schema}]`. Prompt caching: `system` as the three text blocks, the
    first with `cache_control: {type: "ephemeral"}`; every message's content as blocks, and the same `cache_control`
    on the last block of the last message, in every round. Stream events: `content_block_start` (`tool_use`),
    `content_block_delta` (`text_delta`, `input_json_delta`, `thinking_delta`), `message_delta`. Results go back as a
    user message with `tool_result` blocks.
  - Images: OpenAI `image_url` parts, Anthropic `image` blocks with base64 `source`. PDFs are sent as their text,
    never as files.
    Status: not done. `AIMessage` is text, so a turn's documents go as text (the app's `withFiles`) and images
    don't go.
  - As the web: an endpoint that refuses the first request with tools is asked again without them; after 6 rounds the
    answer ends with "_(Demasiadas consultas seguidas; prueba con una pregunta más concreta.)_".
  - Tested in `AskTests` with SSE bodies in each provider's shape through a `URLProtocol` stub (written by hand, not
    recorded from the real APIs).
- On PCC, run the same loop through `LanguageModelSession(model: PrivateCloudComputeLanguageModel(), tools:
  instructions:)`. Foundation Models runs the tools itself; the `Tool` adapters below emit the `.tool` events from
  inside `call(arguments:)`.
  - Reasoning level `.moderate` for the Asistente, `.light` for dashboards.
  - About 300 tokens per payslip, plus about 4K for the rest of the prompt and the tools (o200k counts; check with
    `tokenCount(for:)`, Apple's tokenizer differs), so 32K holds about 70 payslips with room for the conversation.
    Past that, PCC switches to the retrieval set below, with the last 12 payslips inline.

### On `AppleOnDevice`: compact prompt + retrieval tools

The full prompt doesn't fit in 4K or 8K. The on-device Asistente gets:

- `AskPrompts.compactSystem(...)`: who it is, today's date, the drawing rules shortened to the chart fence only (no Vue
  components on device), the yearly summaries for at most the last 3 years in a short table, and the renta rules in 3
  lines. Budget ≤ 1,500 tokens; measure it in a test.
  Measured on a Mac with a 4,096-token model: 856 tokens with 3 years, the company's shares and the memories.
- Fewer than 6 tools: each definition costs context. The five cost 635 tokens together (1,113 at first: short
  descriptions, few `@Guide`s, and no nested `partidas` schema, which alone cost ~400).

```swift
DeviceTool<YearArgs>      // "resumen_anual" (año) → the year's entry of AskPrompts.summaries, numbers to 2 decimals
DeviceTool<PayslipsArgs>  // "nominas" (año, mes?) → a row per payslip [month name, kind, gross, ded, net, IRPF, %];
                          //   with mes, that month's payslips whole, items included
DeviceTool<ConceptsArgs>  // "conceptos" (año, texto?) → Desglose's rows [concept, kind, earned, deducted, months];
                          //   any word of texto, dots ignored; at most 30
DeviceTool<QuoteArgs>     // "cotizacion" (simbolo, desde?, hasta?) → the market tool, 30 points
DeviceTool<RentaArgs>     // "renta" (año, tema?, datos?) → what's saved, the LawRules whose topic or text has a word of
                          //   tema (at most 6, with their sources), else the topics; datos are saved as guardar_renta
```

  `DeviceTool` is one generic `Tool` whose `call` goes to `ToolRunner`, which emits the `.tool` events. Left out on
  device: `buscar_valor`, and `partidas` (the Renta wizard turns the saved facts into items). The month goes by name
  because the model misread a numeric month column ("julio" for the 3rd row).
- Answers are short. The conversation so far (its last 6 turns, each cut at 1,000 characters) goes in the prompt. If
  the context overflows before anything was streamed, a new session gets the system + a summary (the last user and
  assistant turns, cut at 300 characters) + the question; after text was streamed, the error goes to the UI.
- Streaming: `session.streamResponse(to:)` gives cumulative snapshots; send `.token(newSuffix)` for the UI's
  fade-in.
- `prewarm(promptPrefix:)` when the Asistente opens. Status: not done (it's the app's call to make).
- Quality, measured with the demo data: "¿Cuánto he cobrado en incentivos cada año?" answers right (3.600 € and
  2.808 €, from `resumen_anual`). "¿Qué mes tuvo la retención de IRPF más alta y por qué?" reads the right rows with
  `nominas` but can still name the wrong month: a limit of the model, not of the data it gets.
  In the app (iOS 27.1 simulator, one payslip), "Compara mi líquido medio mensual entre años" never called a tool:
  it wrote `call:nominas{año:2026}` and a made-up result as text, and took the chart example's 48.355,21 € and
  51.200 € as the user's 2024 and 2025. So the compact prompt's chart example has no figures (`…`), and it says to
  call tools rather than write them, and not to call one when the table has the answer. After that, no invented
  years, but the sums are still wrong ("líquido = bruto − neto"). The Asistente's engine line says "comprueba sus
  cuentas" on device.
- What it writes wrong, repaired by the Markdown renderer for every engine: Markdown inside a plain ```` ``` ```` fence
  (rendered as Markdown when it has `**`, `#` or `|`), and a chart left unfenced or fenced as `json` (drawn).

### What the UI renders

The answer is Markdown with two fenced kinds (DESIGN.md has the views):

- ` ```chart ` → `AIChartSpec` JSON `{type: bar|line|area|donut, title, index, data, categories[{key,label}], stacked,
  format: eur|pct|num}` → Swift Charts. If it can't be decoded, show "No se pudo dibujar este gráfico.".
- ` ```vue ` → an AI-written Vue 3 component.
  - It runs in a `WKWebView` with the bundled `vue.global.prod.js` (no CDN), on a page with CSP `default-src 'none';
    script-src 'unsafe-eval' 'self'; style-src 'unsafe-inline'`.
  - A `WKContentRuleList` blocks every network load, and `WKWebsiteDataStore.nonPersistent()` keeps nothing.
  - `props.data = { payslips, years, shares }` (`shares = { discount, lots, years: holdingsByYear(lots).map(quoted) }`, the lots at the memory's ESPP discount); `quote(symbol)` is bridged with `WKScriptMessageHandlerWithReply` to
    `MarketClient`.
  - The theme's colours go in as CSS variables (`--text`, `--muted`, `--border`, `--bg-elevated`, `--primary`,
    `--chart-1…6`), and the height is reported to native through `ResizeObserver` (16–2,000 pt).
  - Not on watchOS or in widgets. Keep a setting "Componentes interactivos de la IA" (on) to turn them into a code
    block.
  - Status: done in `App/Asistente/AIComponent.swift`, with the web's CSP (`script-src 'unsafe-inline'`, since the
    page is one HTML string). `WKContentRuleList`'s `url-filter` has no `|`, so it's one block rule per scheme; if the
    list doesn't compile, nothing loads. The view is blurred by "Ocultar cifras".

### Tool steps

`AssistantSteps` shows what the model looked up. It has the same titles as the web: "Cotización de X", "Búsqueda de
«t»", "Datos de tu renta Y", "Normativa IRPF Y". Store them with the conversation; unfinished ones become
"Interrumpida". All the steps of one answer are one group, closed: its label is the step running (with a spinner) or
what was looked up ("Tus 3 nóminas · 2 consultas"); opening it lists each step.

### The engine of one conversation

The line under the input ("Private Cloud Compute") is a menu of the engines that are ready, the usual one first; for
the server, its models (`/api/native/v1/models?for=ask`). The choice is the conversation's (`ChatSession.engine`,
`.serverModel`), not Ajustes', and a new conversation starts with the usual one again.

### Work documents

The person's contract, convenio and pay or benefits documents (`WorkDocsView`, from a payslip): their text only, ids
taken out (`WorkDocs.clean`, `redactIds`). With a server they're stored there (`/api/native/v1/workdocs`, read here with
PDFKit) and only the server's AI uses them; on the device they're a file in Application Support, and the device's
engines get them with `buscar_documentos`: the user's own AI, Apple's on-device model and Private Cloud Compute.

### Payslip concepts

What each concept of the payslips is, in one sentence (`ConceptPrompts`, the server's `CONCEPTS_PROMPT`): written once
per language. With the server's AI, `POST /api/native/v1/payslips/concepts` writes and keeps them; otherwise the
device's engine writes them (`AITask.card`, 30 at a time, the open payslip's first) and they're kept in UserDefaults.
Each line of a payslip shows its description; tapping it opens `ConceptSheet` (its chart, totals and "Preguntar a la
IA", which opens a new conversation with the question).

## Renta wizard

The same step as `rentaStep`:

- the pending question's answer goes into `facts` as `"{question} → {answer}"`;
- system = `RENTA_WIZARD_PROMPT(year, today)`;
- user = `rentaWizardContext(...)`;
- the answer becomes `items`, `question` and `summary`, cleaned by `cleanProfile`;
- `next` is `nil` past `RENTA_MAX_FACTS` facts.

- Guided generation on Apple engines:

  ```swift
  @Generable struct RentaStep {
    @Guide(.maximumCount(40)) var items: [RentaItemReading]   // kind, label, amount, note
    var question: RentaQuestionReading?                       // text, why, options (0–5), input: number|text
    @Guide(description: "1 a 3 frases") var summary: String
  }
  ```

- On device, the law text (`lawText`, several thousand tokens) doesn't fit. Give the model a `normativa` tool that
  returns the **rules for one topic** (`LawRule`s whose topic matches: vivienda, hijos, ahorro…) instead of the whole
  text. Each rule is short and has its source id, so notes can still cite `[id]`.
- Server mode with `ServerAI`: `POST /api/native/v1/renta/wizard`.

## Cards

The port of `cardAi`:

- the data is `cardData(ps, profiles, year)` as `JSONValue`;
- the messages are `CARD_PROMPT` + `cardRequest(data, prompt, card?)`;
- parse with `cleanCards`, then `fill` every formula on the data;
- on an error, one retry with `CARD_RETRY(error)`.

On device:

- guided generation with `@Generable struct CardReading { label, icon, value, hint, tone }`;
- the `DATOS` part, about 1,200 tokens of JSON, is trimmed to the fields formulas can use (drop `taxIn`, `last.items`).

Icons stay Lucide names (`i-lucide-landmark`), so cards look the same on the web. The app maps them to SF Symbols
(DESIGN.md has the table) and falls back to `square.grid.2x2`.

## Dashboards

A dashboard request is an Asistente request with `mode: "dashboard"` (4–8 widgets) or `"widget"`. The answer is split
by `toWidgets`.

- On device, ask for **one widget per call**: the first call asks for up to 6 widget titles (`@Generable [String]`),
  then one call per title with `mode: "widget"`. Each widget then appears as it is ready.
  As built (`AppleOnDevice.dashboard`): the titles come from `@Generable WidgetTitles` (at most 6); for each, `ask`
  streams `## Title` itself, then the model writes only the widget's content (no mode text: its `## Título` rule
  would repeat the heading). A direct `mode: "widget"` request gets `ASK_MODES.widget` as on the web. The demo's
  "Mi sueldo año a año…" gave 4 widgets in about 90 s on a Mac.
- "Rehacer con los datos de hoy" re-runs the widget's stored `prompt`.

## Market data

- **Server mode**: `GET /api/native/v1/market/quote` and `/search` (SERVER_API.md). The server's `ask` calls Yahoo
  itself.
- **Device mode, and the tools on every engine but `ServerAI`**: call Yahoo Finance from the app. `MarketClient`
  ports `quote` and `searchSymbols` from `server/utils/market.ts`:
  - `GET https://query1.finance.yahoo.com/v8/finance/chart/{symbol}?interval=…&period1=…&period2=…`, and the same
    for `USDEUR=X` (or the currency's pair) for euros;
  - `GET /v1/finance/search?q=…&quotesCount=8&newsCount=0`;
  - a desktop `User-Agent`;
  - `toQuote` and `closes` from FinanceCore;
  - a 5-minute memory cache.

  It's an unofficial API: on failure show "No se pudo consultar la cotización" and keep going. Validate symbols with
  `^[\w.\-^=]{1,20}$`.
- The ticker is stored in the iCloud key-value store (`ticker`) in device mode, and sent with every `ask` in server
  mode.

## Privacy

| Engine | Payslip text | Scanned PDF | Asistente data | Stored by |
|---|---|---|---|---|
| On device | stays | stays (OCR on device) | stays | nobody |
| Private Cloud Compute | redacted text | redacted OCR text | the prompt | nobody: PCC keeps nothing |
| Server | the PDF, to the user's server | the PDF, to the user's server | on the server already | the user's server |
| Own AI | redacted text | redacted OCR text | the prompt (payslips, profiles) | the provider, by its terms |

The first time a feature would send data to the user's own AI, show a sheet:

- title: "Esto se envía a {proveedor}";
- what goes: "el texto de la nómina, sin IBAN ni DNI";
- buttons: "Continuar" / "Usar Apple Intelligence".

Remember the answer per provider. App Store privacy labels: "Financial Info" is collected only in server mode, by the
user's own server, and the app collects nothing itself.

## Private Cloud Compute: what's required

- Request the **managed entitlement** `com.apple.developer.private-cloud-compute` (developer.apple.com/private-cloud-compute).
  - It's open to developers in the App Store Small Business Program with fewer than 2M first-time downloads across
    their apps, at no cost.
  - If the app outgrows that, there are 6 months to move.
- Without the entitlement, **the first prompt crashes the app**, even though `availability` can say `.available`.
  So the app target sets the entitlement and `SWIFT_ACTIVE_COMPILATION_CONDITIONS: $(inherited) FB_PCC` together
  (project.yml), and registers `ApplePrivateCloud` only `#if FB_PCC`. FinanceAI always compiles it (a package can't
  see the app's flags), behind `if #available(iOS 27, macOS 27, *)`.
  - Granted to team UC3T83K9FR on 2026-12-16 and switched on for the `com.elrumo.finbites` App ID (Additional
    capabilities: "Access to models on Private Cloud Compute"). A team without it removes both lines.
- `PrivateCloudComputeLanguageModel().availability`: `.available`, `.unavailable(.deviceNotEligible)`,
  `.unavailable(.systemNotReady)`.
- **Quota.** There is a daily per-user limit; Apple doesn't publish the number.
  - Read `quotaUsage` before long jobs (`isLimitReached`, `resetDate`).
  - On `quotaLimitReached`, show "Has llegado al límite diario de Private Cloud Compute. Vuelve a estar disponible
    {resetDate, relativo}." with a button that calls `limitIncreaseSuggestion.show()` (iCloud+ raises the limit).
    Then fall back to on-device (chunked) for payslips.
  - Test with Xcode's scheme option that simulates the limit.
- Other errors: `networkFailure` → "Sin conexión: lo leo en el dispositivo" (fall back). `serviceUnavailable` → retry
  once after 5 s, then fall back.

## Apple Intelligence details

- **Locale.** Check `SystemLanguageModel.default.supportsLocale(Locale(identifier: "es_ES"))`. Spanish has been an
  Apple Intelligence language since iOS 18.4. Following Apple's advice for non-English locales, every instructions
  string starts with "Responde siempre en español de España.", unless the app's language is another one the model
  supports (English): then the prompt keeps its `AppLanguage.rule` (docs/I18N.md) and loses that line. Catalan,
  Basque, Galician and Occitan aren't Apple Intelligence languages, so there it answers in Spanish.
  - If the locale isn't supported, the on-device engine reports `.unavailable("Apple Intelligence no está
    disponible en español en este dispositivo")`.
- **Guardrails.** Payslip text can trip guardrails (amounts, "embargo", health insurance). Use
  `SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)` for **reading payslips**,
  which transforms the user's own content. Use the default for the Asistente. On `guardrailViolation`, mark the
  reading `review` with "Apple Intelligence no ha podido leer esta nómina", and offer another engine.
- **Errors on both OS versions.** Map them to one `AIError`:

  | iOS/macOS 26: `GenerationError` | 27: `LanguageModelError` / others | `AIError` | Message |
  |---|---|---|---|
  | `.exceededContextWindowSize` | `.contextSizeExceeded` | `.tooBig` | Router moves on, or "Es demasiado largo para…" |
  | `.guardrailViolation`, `.refusal` | `.guardrailViolation`, `.refusal` | `.refused` | "Apple Intelligence no ha querido responder a esto" |
  | `.rateLimited`, `.concurrentRequests` | `.rateLimited`, `LanguageModelSession.Error` | `.busy` | Wait 2 s, retry once |
  | `.unsupportedLanguageOrLocale` | n/a | `.unavailable` | as above |
  | `.assetsUnavailable` | `SystemLanguageModel.Error.assetsUnavailable` | `.unavailable` | "El modelo se está descargando" |
  | `.decodingFailure` | `.timeout` | `.failed` | Retry once, then show the error |

- **Model variants (27).** `SystemLanguageModel.default.variant` is `.core3` or `.coreAdvanced3`, and
  `contextSize` gives the real budget. Don't hard-code 4K or 8K.
- **Custom adapters.** Don't use them. `SystemLanguageModel.Adapter` is gone from Apple's documentation for OS 27
  (an official retirement notice is *unconfirmed*).
- **OS 27 extras, optional:**
  - `Attachment` images in prompts: attachments in the Asistente on device.
  - Vision's `OCRTool`: not needed, because the app OCRs before prompting. Note that it isn't available in Simulator.
  - The `LanguageModel` protocol: `CustomEndpoint` *could* conform so every engine runs through one
    `LanguageModelSession`. Keep the own `AIEngine` (it also runs on 26) and consider that later.
  - The Evaluations framework: use it for the payslip reading evals below.

## Testing

- **Prompt builders** (`PayslipPrompts`, `CardPrompts`, `RentaPrompts`, `AskPrompts`, compact variants included):
  - the full ones equal `prompts.json` for its inputs;
  - the compact ones have snapshot tests and token-budget tests on a device with Apple Intelligence.
- **`ToolRunner`**: a `MockEngine` that replays recorded OpenAI and Anthropic SSE streams (record them from the real
  APIs once, into `Tests/Resources/streams/`). Assert the `AIEvent` sequence.
- **Reading pipeline**: `MockEngine` returns canned readings for `sample-payslip.pdf`. Assert redaction before the
  engine sees text, the retry on a wrong total, and the review status.
- **Reading quality** (manual, before each release):
  - Run the on-device pipeline over a folder of real payslips that never goes in the repo (`~/financeBites-eval/`).
  - Count those that add up on the first try, after the retry, and never.
  - Record the numbers in the release notes. Target at least 90 % that add up on a device with 8K context.
- **Router**: given availabilities and sizes, it picks the expected engine, and never moves to the custom endpoint
  without the switch.

## Apple sources

- Foundation Models: https://developer.apple.com/documentation/foundationmodels and what's new,
  https://developer.apple.com/documentation/updates/foundationmodels
- `SystemLanguageModel`: https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel
- Model versions and context sizes: https://developer.apple.com/documentation/foundationmodels/detecting-available-apple-foundation-models
- `LanguageModelSession`: https://developer.apple.com/documentation/foundationmodels/languagemodelsession
- `Tool`: https://developer.apple.com/documentation/foundationmodels/tool
- Errors on 27: https://developer.apple.com/documentation/foundationmodels/languagemodelerror
- Languages: https://developer.apple.com/documentation/foundationmodels/supporting-languages-and-locales-with-foundation-models
- Private Cloud Compute: https://developer.apple.com/documentation/foundationmodels/adding-server-side-intelligence-with-private-cloud-compute
  and eligibility, https://developer.apple.com/private-cloud-compute/
- WWDC26 session 241, "What's new in the Foundation Models framework": https://developer.apple.com/videos/play/wwdc2026/241/
- PDFKit lines: https://developer.apple.com/documentation/pdfkit/pdfselection/selectionsbyline()
- Vision documents: https://developer.apple.com/documentation/vision/recognizedocumentsrequest
