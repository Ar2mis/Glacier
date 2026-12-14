# Changelog

## 2026-12-13 — Restore Mac verification after DI-18 and DI-19

- Preserve ordinary word-limited captions while capping long text at 160
  graphemes. Test exact suffixes, including joined emoji, with explicit limits.
- Correct the Word XML fixture to distinguish permitted characters from the
  disallowed scalars it tests. Keep the production XML filter unchanged.

## 2026-12-11 — Restore the Mac reading-duration regression test

- Exercise the production clamp and read saved test values before removing them.
  Fix recursive writes in the reading duration, opacity and shadow settings by
  publishing only the sanitized value. Test edits and reloads and restore
  original preferences after the session suite.
- Add bounded daily tasks for subtitle sizing and Word export.

## 2026-12-07 — Make daily updates recover cleanly from API interruptions

- Retry temporary OpenAI server failures within the existing bounded retry
  budget. On a scheduled quota block, record a visible deferral and try again
  at the next scheduled run. Preserve strict failure reporting on manual runs.
- Add a manual API-only check and skip post-daily macOS jobs unless the
  triggering attempt actually merged a proposal. Keep the existing merge gate.
- Add two narrowly scoped caption preferences to the daily backlog.

## 2026-12-07 — Improve Word study-note pagination and accessibility

- Complete DI-15 manually. Let the map and outline flow after the summary while
  keeping each transcript on a new page. Keep heading lines together and with
  the following content.
- Limit the diagram height to fit on a page and give it a screen-reader title
  in addition to the existing text description. Verify the generated Word XML.

## 2026-12-04 — Export Markdown study notes alongside Word

- Complete DI-14 manually. A full lecture export includes a matching Markdown
  file with the Chinese summary, English outline and full transcripts in English
  then Chinese. Notes are escaped and transcript text stays literal.
- Retrying an export can fill in a missing companion without recreating the Word
  file or replacing a Markdown file that already exists.

## 2026-12-03 — Harden lecture exports

- Complete DI-12 and DI-13 manually while the daily workflow is blocked by the
  OpenAI API credit balance.
- Report missing, duplicate, unknown or blank translation parts by ID. Validate
  restored checkpoints before exporting a complete Word document.
- Keep Chinese and compound emoji intact when shortening course and title
  components. Avoid reserved device names and leave room for the export suffix.

## 2026-12-01 — Keep the caption panel within the display

- Complete DI-11 manually after the daily proposal stopped at an exhausted API
  credit balance. Restore defaults for missing or non-finite caption sizing
  preferences and clamp saved values to the same limits used by the controls.
- Keep the panel on the selected display when a saved bottom offset would place
  it offscreen. Cover small secondary screens and ordinary placement in native
  tests without changing transparent or click-through behavior.

## 2026-11-30 — Diagnose daily API failures and repair native regressions

- All eight scheduled proposals on November 23–30 failed with HTTP 429 before
  generating a patch. Historical logs withheld the error category. Add safe
  quota/spending-limit/authentication diagnostics and bounded retries only for
  explicit temporary rate limits, respecting Retry-After and a shared retry
  budget. No response messages, keys or account identifiers enter diagnostics.
- Add offline regressions for quota/no-retry behavior, redaction, malformed
  responses, delay headers, exhaustion and timeout budgets. Unsuccessful runs
  still fail visibly and leave roadmap completion and main untouched.
- Fix the DI-09 preview regression: idle observations preserve a deliberate
  preview, unknown transcript text only updates an active session, and user Stop
  closes the preview. Test these through actual CaptionModel entry points.
- Fix DI-10's nonexistent NSMenuItem.performClick test API. Share production menu
  construction with tests, verify shortcut bindings and dispatch actions using
  NSMenu.performActionForItem(at:). This compile error also prevented the local
  updater from replacing the previously installed Dev app.
- Preserve the existing daily schedule, scheduled-only jitter, Ubuntu merge
  gate and post-merge native Mac/iOS verification. DI-11 remains pending; this
  repair does not claim that the API account quota has been restored.
- Verification: 50 portable Python tests, 67 native session simulations, 36
  streaming checks, Core/caption/pipeline/soak tests and independent Word export
  readers passed locally. APP_STORE compilation, signed entitlements and sandbox
  storage smoke passed with the installed Mac SDK; full Xcode target/Archive
  verification remains separate. API billing recovery is an external requirement.

## 2026-11-20 — Repair daily proposal generation and verify bot merges natively

- Diagnose November 15, 16 and 19 proposal failures as non-matching generated
  replacement text. Add up to three bounded repair attempts with sanitized
  path/count feedback and read-only patch/whitespace preflight before upload.
  Exact matching, scope, assertion preservation, secret checks and merge policy
  remain enforced; exhausted attempts leave main and completion metadata intact.
- Retain sanitized generation diagnostics on failure. Add regressions for repair,
  exhaustion, whitespace, concurrent edits and non-retryable scope/API errors.
- Add read-only native Mac/iOS verification of the main snapshot after successful
  daily completion. Bot PR builds can expire waiting for GitHub approval without
  running any jobs; this independent route does not change PR approval policy or
  claim native checks ran before the existing portable-only automatic merge.
- Preserve the 01:30 UTC cron, scheduled-only four-hour jitter, Ubuntu gate,
  expected base/head checks, conditional squash merge and draft restoration.
- Repair the newly merged DI-08 tests, which accessed private CaptionModel fields
  and manually assigned the state they purported to verify. Inject an observer
  fixture through the actual callbacks instead. Rotate observer generations on
  failure/reconnect, cancel failed observation and reject late callbacks without
  starting a new Wispr recording; keep private state private and store automation disabled.
- Verification: 42 Python tests, 50 native session simulations, 36 streaming
  checks, shared Core/pipeline/soak and Word export checks, APP_STORE compilation,
  signed entitlements and sandbox persistence all passed locally. A real OpenAI
  proposal passed validation in an isolated checkout without applying it to main.


## 2026-11-18 — Parakeet streaming and GPT-first captions (0.7.1 / 13)

- Added pinned FluidAudio 0.18.3 and pinned Parakeet EOU Core ML assets to
  GlacierCore; Mac/iOS offer 320ms and 160ms modes alongside WhisperKit, Apple
  Speech and cloud providers. Fresh settings select Parakeet 320ms and GPT;
  existing saved choices are preserved.
- Warmed deferred inference before microphone capture, guarded delayed EOU
  boundaries against newly started speech, bounded decoder/token history, and
  drained audio/model lookahead into the existing full-lecture journal on Stop.
- Removed the 2.5-second first-Chinese-token switch to Apple. Slow successful GPT
  requests continue; genuine errors/missing setup retain visible fallback. iOS
  now identifies the active translation engine and explains fallback reasons.
- Added model-free EOU/cancellation/Stop regressions, a paced same-file ASR
  comparison CLI and an opt-in real Parakeet → Mac CaptionModel → GPT probe.
  Updated native standalone test flags for transitive C modules and SDK/model
  attribution, privacy/support pages and setup instructions.
- Measured on M5: on a 22.416s synthetic biology clip, Parakeet 320ms first text
  0.834s / WER 7.5%; WhisperKit Base 1.708s / 37.7%; Turbo 2.200s / 0.0%.
  All three scored 0/22 word edits on the separate public human-speech fixture.
  These are small paced-replay samples, not classroom or iPhone guarantees;
  detailed method, limitations and reproduction steps are in docs/ASR_COMPARISON.md.
- Real GPT integration produced streamed Chinese without Apple fallback, saved
  complete raw English and hid captions on Stop. Native sandbox model download,
  storage and real inference also passed. Full local verification passed: 36
  Python tests, 36 streaming checks, 43 session simulations, Core/caption/soak
  checks, full/offline Word readers, APP_STORE compilation and signed sandbox
  storage/entitlement checks. Hosted Xcode target builds remain a separate gate.


## 2026-11-18 — Mac App Store preparation (0.7.0 / 12)

- Added native sandboxed GlacierMac and isolated GlacierMacDev targets, configurable
  bundle/team settings, shared icon/privacy resources and iOS 18 Translation readiness.
- Compiled Wispr accessibility control out of store builds; added per-provider
  audio/text consent checks before network requests. Apple local translation is the
  new-install default; cloud captions can fall back after a 2.5-second first-token wait.
- Moved model initialization off the decoder actor, made preparation waiters
  cancellable/bounded, serialized inference across restarts, and added explicit
  prepare-without-recording controls. Full text and Stop-tail handling remain tested.
- Added security-scoped export folders, an offline English Word export, original
  geometric ice-cube assets, privacy/support documents and generated static HTML.
- Local updater now installs only Glacier Dev.app with a .dev identity and separate
  data; official Glacier.app is protected by the atomic installer guard.
- Local verification passed: 36 Python checks, 36 SSE checks, 42 session
  simulations, Core/caption/soak checks and independent full/offline Word readers.
  APP_STORE compilation, signed-entitlement/AX-symbol inspection, real sandbox
  credential persistence and an actual Apple Translation UI smoke also passed.
  The current local toolchain is Command Line Tools; hosted Xcode target builds
  are separate from these checks. Distribution signing, App Store validation and real classroom/device acceptance
  remain release gates; no approval or measured end-to-end latency guarantee is claimed.

## Unreleased

### DI-06: Honor dated translation retry instructions (2026-11-17)
- Add a shared Retry-After parser for nonnegative seconds and the three HTTP date formats, with an injectable reference time and fixed POSIX locale/GMT handling.
- Clamp past dates to zero and fall back to the existing retry policy for missing, malformed, non-finite or out-of-range values. Keep provider error messages sanitized and preserve permanent quota/access error classification.
- Use the parser in both complete-response and SSE error paths. Add deterministic date/invalid-value cases and mocked HTTP-date rate-limit coverage across OpenAI, Gemini and DeepSeek; no real API requests or keys are used.
- Verification: full native `CI=true bash scripts/ci.sh`, including 34 portable tests, 33 stream checks, 41 session checks, shared Core, accelerated soak, Word export/recovery validation and the daily workflow guard.

### DI-05: Consistent course glossary prompts (2026-11-17)
- Reuse GlacierCore's course vocabulary normalization for OpenAI, Gemini and DeepSeek translation prompts: trim empty lines, remove case-insensitive duplicates and preserve the first term's spelling and bilingual mapping.
- Apply the 4,000-character limit after deduplication, including newline separators, without cutting a technical term in half.
- Add native pipeline regression coverage for repeated, blank, bilingual and over-limit glossaries, idempotence and all three provider request bodies. Verification: native pipeline suite, portable checks and daily workflow guard.

### Reduce Chinese translation head-of-line delay (2026-11-16)
- The owner confirmed that 0.6.4 made English noticeably faster, while Chinese still lagged. This follow-up targets translation scheduling without changing ASR models or discarding the full lecture transcript.
- Request Chinese before cleaned English using an explicit instruction, required-field order and deterministic JSON schema serialization. Retain strict completion validation and the existing conservative glossary/negation rules.
- Allow at most two live cloud requests, spaced by at least 800 ms. Coalesce pending work to the newest ready source; keep Apple translation and reading-priority mode serial.
- Keep out-of-order results in their exact-source history entries without rewinding displayed Chinese. Stop/restart cancels all active requests and rejects late callbacks. Network retry backoff and Apple fallback remain available.
- Verified the full native build and shared Core suite, 41 session assertions, 34 portable tests, accelerated two-hour soak, Word export/recovery checks and the daily workflow guard.
- Three synthetic GPT-4o mini smoke requests produced first Chinese in 2.51, 0.77 and 0.62 seconds, before cleanup completed. These are network-dependent translation-only samples, not end-to-end classroom latency measurements.

### Catch up during continuous speech (2026-11-16)
- Local voice testing confirmed the ice starts the microphone and stops/finalizes the recording, but the user still experienced caption latency.
- Decouple live English from GPT and stable-prefix translation scheduling: raw ASR drafts appear immediately, previous Chinese stays visible with a catching-up label, and older translation replies cannot rewind the English. Reading-priority mode still holds matched pairs.
- Stop treating capitalization/punctuation revisions as entirely unstable speech. Preserve real word-change and negation checks.
- In live-follow mode, translate the newest ready sentence after a busy request and discard superseded queued requests, preserving all source history and the separate full-lecture journal. Reading-priority mode retains ordered translation.
- Shorten live-only coalescing waits to 150 ms / 700 ms, with regression coverage for busy translation, retained unready work, complete source history and punctuation-only ASR changes.
- Verified the full native suite: build, shared Core, 35 session assertions, 34 portable tests, accelerated soak and Word archive validation. The user voice test and transcripts remain local and are not committed.

### Responsive ice startup and live streaming (2026-11-15)
- Reproduce the desktop startup stall in Core ML encoder specialization. Start microphone ingestion independently of model readiness, prewarm downloaded models on Mac launch without opening the microphone, use complete-cache lookup without remote enumeration, and retain the prepared Mac Whisper adapter. Hardware compute defaults and model choices are unchanged.
- Accept the first inactive-window ice click, ignore the second click of a double-click, show persistent preparation/cancel state, and report startup failures beside the ice. Announce recording only after microphone startup succeeds.
- Ingest audio while decoding and coalesce superseded partials at a 0.75-second audio cadence. Preserve ordered final windows and the Stop tail with a bounded, explicit overload failure.
- Stream validated bilingual fields from Responses SSE, while requiring a successful completion before treating translation as final. Handle split escaped/Unicode JSON, refusal, failed/incomplete streams and size bounds.
- Default Mac captions to live follow without the forced five-second presentation queue. Keep the previous bilingual pair until the next useful translation arrives; reading-priority dwell remains selectable.
- Verified native build, shared Core checks, all seven Swift suites (32 session assertions), 34 portable tests and schedule guard. A synthetic real GPT-4o mini request produced its first bilingual update in about 1.1 seconds and completed in about 2.2 seconds; this excludes ASR and is not a classroom latency guarantee.

### Readable live captions and transcription context (2026-11-14)
- Stop incoming Whisper partials and fast translations from replacing a just-completed bilingual pair. Add a five-second default reading interval (2–12 seconds), a bounded revision-coalescing presentation queue and immediate cancellation on Stop.
- Translate stable prefixes before the ASR final boundary, while preserving full raw hypotheses/finals in the lecture journal. Use cleaned English in subsequent translation context so corrected terminology does not revert to the recognition error.
- Default Mac to WhisperKit Large v3 Turbo, retain Base for mobile/low-memory use, and condition decoding on bounded course vocabulary and previous finalized text. Show the active translation engine explicitly.
- Synthetic Turbo speech testing found a remaining technical-word error; real GPT-4o mini cleanup corrected it and produced Chinese while preserving negation/net-movement meaning. This is not evidence of zero-error live classroom recognition.
- The prior API key was successfully migrated to private persistent storage; the actual desktop GPT-4o mini connection test passed. Native verification passed the Mac build, shared-core tests, all seven Swift suites, 25 session assertions and 34 portable tests.

### Reliable desktop credentials and automatic Apple fallback (2026-11-14)
- Unify Mac ASR, live translation and archive credential loading through GlacierCore. Persist user-saved or migrated keys outside the bundle in a private config file; preserve them when an ad-hoc rebuild loses Keychain access. iOS stays Keychain-only.
- Add one-click Test Connection using the selected live caption model, persistent save after a successful test, clear status, and one-time legacy Keychain migration. No credential values are logged.
- Seed missing OpenAI credentials from literal environment/shell/.env assignments during local updates, without executing shell files or replacing saved/deleted keys. Malformed config files remain intact.
- Initialize installed Apple English–Chinese translation automatically and retry the same caption locally on the first cloud failure. Missing language packs show actionable download instructions; English capture continues.
- Native verification found DI-04's invalid Swift regex literal. Replace the unsafe custom regex with bounded NaturalLanguage token merging; keep and pass every existing academic abbreviation/decimal regression.
- Verified native Mac build, shared-core checks, all seven Swift suites, 22 session assertions, 34 portable automation/migration tests, accelerated soak and Word export. A real Apple translation probe and caption fallback succeeded using installed language packs; live OpenAI verification still requires an accessible user credential.

### Complete WhisperKit lectures and unattended local updates (2026-11-13)
- CORE-06: persist every GlacierCore ASR utterance in a private on-device journal, replacing partial revisions without duplicating text and retaining raw English after export.
- WhisperKit Stop drains queued PCM and the resampler tail, decodes residual speech, waits for persistence, and queues the existing complete-transcript archive. Captions hide immediately; repeat Stop/restart cannot interrupt finalization.
- Mac and iOS now export Word without Wispr: Chinese summary, rendered mind map, English outline, full English then full Chinese. Mac writes course/topic folders on Desktop; iOS writes Documents/Glacier with sharing and foreground recovery.
- Preserve translation checkpoints across API/network failures and app relaunches. Stable session IDs make archive handoff idempotent. Interrupted captures and adapters without guaranteed final audio flushing are explicitly labelled.
- Reuse one OOXML/ZIP writer across Mac and iOS; retain the Mac Wispr archive and existing credentials/providers. Raw audio files are not retained; crashes cannot reconstruct audio that was never recognized.
- Add AGENTS.md standing instructions to verify, commit and push authorized changes to main, plus a CI guard for 01:30 UTC cron, scheduled-only four-hour jitter and conditional main squash merge.
- Add a 1 PM Eastern local updater with hourly retry eligibility, clean-checkout/local-commit guards, detached native verification, signature checks, atomic installation and rollback copy. Active Glacier sessions defer installation.
- Local verification: all native suites and shared-core checks pass, including 1,002 saved utterances, final-audio draining, 19 session assertions, network-loss archive recovery, accelerated soak and Word generation; 30 portable automation/updater tests pass. Independently validated DOCX ZIP/XML and visually checked all eight synthetic document pages. Native iOS compilation is checked by the hosted Simulator job.

### Shared WhisperKit transcription and bilingual refinement (2026-11-13)
- Added GlacierCore with pinned WhisperKit 1.1.1, Base/Turbo selection, bounded PCM capture, Apple SFSpeechRecognizer, OpenAI chunked audio transcription and Deepgram streaming options.
- Added one-pass English cleanup/Chinese translation with strict structured output, course vocabulary, preserved source text, bounded context and explicit cloud audio/text disclosure.
- Added a foreground iOS SwiftUI app and unsigned simulator build check; retained the macOS overlay, Wispr path and existing translation/archive providers.
- Fixed DI-02's generated native test: it mutated private setters, dequeued before debounce, and asserted an incorrect rolling-context boundary. Tests now exercise public buffer behavior and reject stale cleanup results.
- Updated the daily cron to 01:30 UTC (8:30 PM EST / 9:30 PM EDT) with its existing 0–4 hour scheduled jitter. The immediate run skipped jitter but rejected its DI-03 patch before publishing; no change was merged from that failed run.
- Verification: native macOS build, shared-core checks (including a mocked single-request bilingual response), all seven legacy Mac suites, 21 automation tests, and GitHub-hosted iOS Simulator compilation. A local WhisperKit Base smoke test correctly transcribed synthetic speech about a cell membrane and osmosis; it used no microphone or cloud ASR.
- Preserved recent bilingual-pair display during continuous ASR revisions while retaining exact-source guards for stored history; the session regression suite caught and verified this distinction.
- No claim of live lecture accuracy, iPhone performance, live provider access, or an App Store/notarized release. Full independent-ASR archiving and final-utterance flushing remain on the roadmap.

### Caption queue — DI-01 (2026-11-13)
- Prune obsolete debounce timestamps during sentence merges and history expiry, while preserving the initial timer for pending transcript revisions.
- Corrected the generated expiry fixture, which advanced only ten seconds, and added regressions for the five-minute boundary, empty observations, continuous revisions, and restored sentence suffixes. Private-state inspection now fails explicitly if unavailable.
- Verified on Apple Silicon macOS 27.2 with `CI=true bash scripts/ci.sh`: native app build, shell/Python syntax, 18 automation tests, and all seven Swift verification suites passed, including streaming/session faults, the accelerated two-hour soak, and Word export. Live microphone/Wispr/provider testing was not part of this verification.

### Repository and automation
- Hardened asynchronous session tests with bounded waits for completed state and unbuffered failure diagnostics after an intermittent hosted-runner assertion. All 15 session checks still pass, including an explicitly observed late callback after cancellation; application timing was not changed.
- Normalize duplicated blank lines at the end of generated Swift files before draft/verification, with a regression test. Two DI-03 attempts were correctly rejected by the whitespace gate; this formatting-only normalization preserves internal whitespace and all existing validation gates.
- Added scheduled 0–4 hour jitter and automatic squash merging after Ubuntu portable checks. Candidate PRs are opened as drafts before verification; failures retain a draft. Automated completion records the portable-only verification level, not native build success.
- Moved daily proposal verification to Ubuntu-only portable checks. Draft PRs explicitly require native Mac verification; roadmap completion and changelog updates remain manual until then.
- Documented the native macOS architecture, setup, privacy boundaries and known limitations.
- Added a scoped 15-task roadmap and a guarded OpenAI-powered daily improvement pipeline.
- Added CI and offline automation tests. Daily proposals require portable checks; completion requires native checks and human PR review.
- Updated the synthetic audio-conversion fixture to signed 16-bit PCM, verified the output format, and skipped optional speech-asset discovery in headless CI.

## 0.4.0 — existing local prototype

- Wispr UI integration, transparent bilingual overlay, draggable ice launcher and 30-second history.
- Provider-specific streaming translation, retry classification, stale-session guards and Apple translation fallback.
- Resumable full-transcript translation and Word study-note export.
- Synthetic stream, queue, session, accelerated-soak and archive verification programs.

This entry describes the imported prototype, not a published or notarized release.

## 2026-11-13 — DI-02

- Exclude unfinished translations from subsequent sentences' translation context.
- Ubuntu portable checks passed; native Swift build/tests NOT run. Completed under the configured automatic portable-only policy.

## 2026-11-13 — DI-03

- Bound extremely long unpunctuated caption segments at whitespace without losing source characters.
- Ubuntu portable checks passed; native Swift build/tests NOT run. Completed under the configured automatic portable-only policy.
- Subsequent local verification of merged PR #4: `CI=true bash scripts/ci.sh` passed the native Mac build, shared-core checks, all seven Swift suites and 22 automation tests. Unicode/whitespace reconstruction, session behavior, accelerated two-hour soak and Word export passed. The shared iOS target also compiled successfully in GitHub-hosted Simulator CI; lecture/device accuracy remains unmeasured.

## 2026-11-14 — DI-04

- Improve sentence splitting around academic abbreviations and decimal numbers.
- Ubuntu portable checks passed; native Swift build/tests NOT run. Completed under the configured automatic portable-only policy.

## 2026-11-18 — DI-07

- Limit accumulated SSE translation content independently of the per-line limit.
- Ubuntu portable checks passed; native Swift build/tests NOT run. Completed under the configured automatic portable-only policy.

## 2026-11-20 — DI-08

- Recover the Wispr observer after a terminal transcript-gap failure.
- Ubuntu portable checks passed; native Swift build/tests NOT run. Completed under the configured automatic portable-only policy.

## 2026-11-21 — DI-09

- Preserve recording state when repeated unknown Wispr observations arrive.
- Ubuntu portable checks passed; native Swift build/tests NOT run. Completed under the configured automatic portable-only policy.

## 2026-11-22 — DI-10

- Add keyboard shortcuts for opening settings and the 30-second history window.
- Ubuntu portable checks passed; native Swift build/tests NOT run. Completed under the configured automatic portable-only policy.

## 2026-12-08 — DI-16

- Clamp stored subtitle shadow and background opacity preferences.
- Ubuntu portable checks passed; native Swift build/tests NOT run. Completed under the configured automatic portable-only policy.

## 2026-12-09 — DI-17

- Clamp the saved caption reading duration to the existing Settings range.
- Ubuntu portable checks passed; native Swift build/tests NOT run. Completed under the configured automatic portable-only policy.

## 2026-12-12 — DI-18

- Bound single-token subtitle tails for unspaced or malformed input.
- Ubuntu portable checks passed; native Swift build/tests NOT run. Completed under the configured automatic portable-only policy.

## 2026-12-13 — DI-19

- Filter invalid XML scalars from exported Word text.
- Ubuntu portable checks passed; native Swift build/tests NOT run. Completed under the configured automatic portable-only policy.

## 2026-12-14 — DI-20

- Preserve tabs and line breaks inside Word study-note paragraphs.
- Ubuntu portable checks passed; native Swift build/tests NOT run. Completed under the configured automatic portable-only policy.
