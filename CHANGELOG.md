# Changelog

All notable changes to this project will be documented in this file.

## [Unreleased]

### Fixed

- **`reject`, `ratify` and `explain` find a fact whose short id is all digits.** About 1 in 43 short ids has no letters, and those were read as row numbers, so the fact was reported as not found. `memory.explain` had the same problem.
- `memory.explain` shows the observations a fact came from when you look it up by short id, not only by row number.

## [0.15.0] - 2027-01-01

Theme: **Claude can look up what you discussed before.** No schema changes.

### Upgrade Notes

- **Nothing to set up.** Past sessions are imported a few at a time as you start new ones. To import them all now, run `claude-memory history --import` in each project.
- **Conversations are kept as text files** in `.claude/claude_memory/history`, until you delete them. To turn this off, set `CLAUDE_MEMORY_NO_HISTORY=1`.

### Added

- **Claude can search your past conversations.** What you and Claude said in each session is saved as a text file in `.claude/claude_memory/history`, and each new session is told where to look. On 40 questions about real past work, Claude answered 38 correctly, against 15 with `CLAUDE.md` and its own memory alone ([report](docs/evals/replay_2026-12.md)). The questions were written from conversations the history holds, so this measures recall of things that were said, not of everything you might ask.
  - Past sessions are imported a few at a time when a session starts, from Claude Code's transcripts and, for sessions it has since deleted, from the memory database.
  - Tool output, credentials, messages tagged `<private>` with their replies, and scripted sessions are left out.
  - The folder ignores itself in git, only you can read it, and ordinary project searches skip it.
  - It also works in git worktrees and subfolders.
- `claude-memory history` shows what is saved, and `--import` imports every past session at once. Set `CLAUDE_MEMORY_NO_HISTORY=1` to turn history off.
- **Memory starts by itself in a git repository that was never set up.** Hooks used to fail silently until `claude-memory init` created the `.claude` folder.

### Fixed

- **Hooks use the repository's database from a worktree or subfolder.** 0.14.0 fixed this for the CLI and the MCP server, but hooks still used the current folder.
- **Several hooks can open a new database at once.** Claude Code runs a session's hooks in parallel, and in a new project all but one could fail while the database was being set up.

## [0.14.4] - 2026-12-30

**Privacy release. Please upgrade, then run `claude-memory redact`.** No schema changes.

### Upgrade Notes

- **Run `claude-memory redact` once.** Earlier versions saved whatever a session contained, including credentials that a command printed. The command removes them from both databases, the search index, and freed space in the files. `--dry-run` counts them first. The sweep also cleans a little after each session.
- **Check that `.claude/memory.sqlite3` was never committed or packaged.** It holds full session transcripts. `claude-memory doctor` warns if git tracks it. If it was ever pushed or published, replace any credentials it held.

### Added

- **Credentials are removed before anything is saved.** This covers common key formats, private keys, passwords in URLs, bearer tokens, and values assigned to names like `API_KEY` or `password`, in every table and the search index. It is best effort: a secret that looks like ordinary text is not recognised.
- **`claude-memory redact`** cleans databases written by earlier versions.
- **The project database is kept out of git.** New databases, and existing ones at the next sweep, are ignored through `.git/info/exclude`. No project file changes.
- **`doctor` warns** when git tracks or does not ignore a database, and when old text has not been checked for credentials.

### Changed

- Database files can be read only by their owner, and deleted text is overwritten rather than left in free space.

### Fixed

- `<secret>` tags inside a tool call are honoured. The tagged text was removed from the transcript but kept in the saved tool call.

### Removed

- `claude-memory git-lfs`, which set up a project to commit its database. It now explains why not to.

## [0.14.3] - 2026-12-30

Fixes fact search. No schema changes.

### Fixed

- **Recall finds the fact you asked about, not the first ones saved with it.** `memory.store_extraction` saves a session's facts together, and search ranked the batch rather than the facts in it, then returned them in the order they were saved. `memory.recall` also re-sorted its results oldest first. Facts are now ranked by their own text whenever they share a source. On questions from real sessions whose answer had been saved, `memory.recall` returned it for 21 of 21, up from 9, and Claude answered 33 of 40 questions correctly, up from 27. This applies to `memory.recall`, `memory.recall_index`, and `memory.recall_semantic`. Existing databases need no migration.

## [0.14.2] - 2026-12-29

Completes the 0.14.1 cleanup for the global database. No schema changes.

### Fixed

- **The automatic sweep covers the global database.** Hooks only swept the project database, so nothing in the global one was ever flagged, retired, or pruned. `claude-memory hook sweep --db PATH` still sweeps only that database.

## [0.14.1] - 2026-12-28

Theme: **Sessions get your real decisions, and keep them.** Upgrade from 0.14.0 promptly: its expiry rule would hide most long-lived facts. No schema changes.

### Upgrade Notes

- **The first sweep cleans up.** It restores facts that 0.14.0 expired by age, and retires stack facts and observations that the regex extractor guessed from transcripts. Nothing is deleted.
- **Facts are no longer extracted automatically from transcripts.** Claude records them with `memory.store_extraction`. Run `claude-memory import-auto-memory` to bring in the notes Claude Code keeps itself.

### Fixed

- **Facts no longer expire because of their age.** 0.14.0 dropped a fact from recall 210 days after it was written unless someone ratified it, which would have hidden most long-lived decisions and conventions. Facts older than 180 days are still flagged for review, and now stay in recall, the published snapshot, and vector search until you ratify or reject them. The first sweep restores any fact that 0.14.0 expired this way. A new value for the same slot now also replaces a flagged one.
- **Recall no longer returns rejected or expired facts.** Search ignored a fact's status, so a fact you had rejected could still come back, and could push a real one out of the results.
- **SessionStart injects your decisions and conventions instead of guesses.** Sections were filled by text search, so "Decisions" listed facts such as `uses_framework = rails` that merely shared a transcript with the word. Across 492 recorded sessions, 2% of injected facts were decisions, conventions, or architecture. Sections are now selected by predicate, newest first, and stack facts are left out.
- **Ingest no longer turns technology names into facts.** The regex extractor recorded any database, framework, language, or platform it found in a transcript, most often in tool output. Ingest now only records the transcript. Facts come from Claude (`memory.store_extraction`, `/distill-transcripts`) or from `claude-memory import-auto-memory`.

### Changed

- **The sweep retires what the regex extractor recorded.** Those stack facts and observations move to `expired`, and conflicts with them are resolved. Nothing is deleted: `claude-memory ratify <id>` restores a fact. Facts you ratified, or that have any other support, are untouched.
- **Conversation is kept indefinitely; tool output expires.** After 30 days a transcript was deleted unless a fact cited it. It is now reduced to what you and Claude said, and deleted only if that is empty. Transcripts cited by a fact stay whole.

### Removed

- The SessionStart prompts asking Claude to extract facts from raw transcripts and auto-memory files. Claude acted on none of the 78 most recent. `claude-memory show --pending` is deprecated and has no effect.
- The distillation-backlog checks in `doctor` and `audit` (C003).

## [0.14.0] - 2026-12-28

Theme: **Facts that expire, and memory that keeps running.** Adds a fact lifecycle with explicit ratification, and fixes several ways memory could stop working or grow without bound. Two schema migrations (v21, v22) run automatically. No breaking changes.

### Upgrade Notes

- **Older facts will start to expire.** The first sweeps after upgrading move active facts that are more than 180 days old to `expiring`, and to `expired` 30 days later unless ratified. Nothing is deleted. Confirm a fact with `claude-memory ratify <id>`, which also restores one that has already expired.
- **Worktrees now share the main repository's project database.** Set `CLAUDE_MEMORY_ISOLATE_WORKTREES` to keep one database per worktree. Existing worktree databases are left in place but no longer read.

### Added

- **Facts now expire unless someone confirms them (#14).** An active fact that is older than 180 days and has not been reaffirmed moves to `expiring`; after 30 more days without ratification it moves to `expired`. Expiring facts still recall, marked for confirmation. Expired facts leave default recall but are never deleted. Being recalled does not reset the clock, so a wrong fact that is often recalled can still age out. Migration v21 adds `reaffirmed_at` and `expiring_since` to `facts`.
- **`claude-memory ratify <fact_id_or_docid> [--scope project|global]`** confirms a fact is still true, resets its clock, and restores it if it was expiring or expired.
- **`memory.list_expiring_facts` and `memory.ratify_fact`** MCP tools let Claude raise expiring facts during a session. Superseded, rejected, and disputed facts cannot be ratified.
- **The dashboard shows expiring facts** awaiting ratification.
- **`doctor` warns when one subject has several active facts on an unrecognized predicate (#21).** Such predicates never supersede, so an outdated value can stay active beside its replacement.

### Fixed

- **A missing embedding gem no longer takes memory offline (#25).** With `CLAUDE_MEMORY_EMBEDDING_PROVIDER=fastembed` set and `fastembed` not installed beside the gem, the `LoadError` crashed `serve-mcp`, `doctor`, and the SessionStart context hook. `Recall` now logs one warning and skips vector search, so lexical recall and context injection keep working; it does not fall back to `tfidf`, whose vectors would not match the existing index. `doctor` reports the missing gem and how to install it.
- **Plugin scripts detect a version-manager shim that cannot run (#25).** `command -v` finds a mise or rbenv shim even when the active Ruby has no `claude_memory`. `hook-runner.sh` now probes the binary after a failure and exits 0 if it cannot run at all; failures from a working binary still propagate. `serve-mcp.sh` probes before starting and returns its JSON-RPC install message.
- **A git worktree no longer gets its own project database under Claude Code.** `Configuration#project_dir` read `CLAUDE_PROJECT_DIR` and returned it directly, so `git_main_repo_root` — added in 20c2731 precisely to stop "duplicate project databases when using git worktrees" — never ran in the environment it was written for. Claude Code sets that variable on every hook and MCP subprocess, pointing at the directory the session started in, so the worktree logic was unreachable outside a bare CLI run, and so was `CLAUDE_MEMORY_ISOLATE_WORKTREES`, which lives behind it. The two are now composed rather than one shadowing the other: the variable says which directory the session is in, git says which repo that directory belongs to, and `CLAUDE_MEMORY_ISOLATE_WORKTREES` remains the way to ask for per-worktree databases. A `CLAUDE_PROJECT_DIR` outside any repo is returned unchanged. Measured on one workspace: 58 of 70 redundant databases, 466 MiB and 704 facts, were worktrees duplicating their main repo. Resolution also no longer inherits `GIT_DIR`/`GIT_INDEX_FILE`, which git exports to its own hooks and which outrank `-C`, so a claude-memory command run from inside a git hook no longer resolves every project to whatever repository invoked the hook.
- **SessionStart no longer reports a spurious hook error on fresh sessions.** The plugin's SessionStart `ingest` hook runs before the new session's transcript file exists, and `transcript_not_found` fell into the catch-all skip branch that exits `WARNING` (1) — so every session started with "SessionStart:startup hook error ... No stderr output" (the skip message went to stdout, which Claude Code doesn't surface on failure). A missing transcript at SessionStart is the expected state, not a warning: it now exits `SUCCESS`, and the remaining catch-all skip reasons write to stderr so any future non-zero exit shows a real message.
- **The sweep no longer aborts on its own pruning step, so databases stop growing without bound.** `ingestion_metrics.content_item_id` was created (v7) as a plain `foreign_key ..., null: false` with no `ON DELETE` action, unlike the sibling `tool_calls` which cascades. `Sweep::Maintenance#prune_old_content` deletes aged content items carrying no provenance, and any such item that still had a metrics row raised `ForeignKeyConstraintViolation` — which escaped the sweeper, so one aged row aborted the entire sweep and nothing was ever pruned. Migration v22 rebuilds the table with `ON DELETE CASCADE`. Observed on a real workspace as a 507 MiB project DB holding 39 facts, where 340 content items were blocking the prune.
- **`sqlite-vec` no longer silently reports itself unavailable on installed gems.** extralite 2.15 has no `Database#load_extension`, so `SqliteVec.load(conn)` raised `NoMethodError`; `VectorIndex#load_extension!` rescued `StandardError` and returned false, which every caller renders as "sqlite-vec not available". The gemspec allowed `~> 2.14` (admitting 2.15) while `Gemfile.lock` pinned 2.14, so the suite and `bundle exec` never saw it and only real installs lost vector recall. 2.15 is the only affected release, since 2.14 and 3.x both have the method, so the dependency is now `>= 2.14, != 2.15, < 3.0` — excluding the one bad version rather than everything above it. 3.x is held back separately: it requires Ruby >= 3.4 where this gem allows >= 3.2, and it turns foreign keys on by default. The probe also keeps its failure reason in `VectorIndex#load_error`, so an unusable extension no longer looks like an absent one.

### Changed

- **Retrieval benchmarks measure vector search again.** The fixture had stopped indexing embeddings, so semantic recall scored 0.0 without failing. Re-measured Recall@5: semantic 0.791, hybrid 0.761 (previously documented as 0.717). The semantic benchmark now fails below 0.6.

## [0.13.2] - 2026-06-27

Theme: **Robustness from a real bug report (issue #7) + a 28MB→606K gem.** Closes [#7](https://github.com/codenamev/claude_memory/issues/7) — three independent failure modes around embeddings, FTS, and process lifecycle — plus two backlog items surfaced alongside it. No schema changes, no breaking changes.

### Fixed

- **Adopting a non-384-dim embedding model no longer hard-fails on an existing DB (#7 Finding 1).** The `facts_vec` vec0 table's width is immutable once created, and `embedding_dimensions` was only recorded *after* a successful index — so a tfidf/fresh DB silently created a 384 table and the first 768-dim insert raised `Expected 384 ... received 768`. `VectorIndex#recreate!` now drops + rebuilds `facts_vec` at the resolved width, and `IndexCommand#handle_dimension_mismatch` reads the table's actual width from its DDL and rebuilds up front (covering the unset-meta case, not just a recorded mismatch).
- **Corrupt FTS5 rank index is now detected and self-heals (#7 Finding 2 + #69).** Concurrent writers can leave `content_fts` so that plain `MATCH` works but `ORDER BY rank` raises "database disk image is malformed" — silently breaking recall while `PRAGMA integrity_check` passes. `doctor` now probes the rank path per DB (`Checks::FtsRankCheck`); the sweep (`PreCompact`/`SessionEnd`) auto-rebuilds on detection (`Sweep::Maintenance#repair_fts_rank`) so recall self-repairs without a manual `compact`; and `LexicalFTS#search` raises a `CorruptRankIndexError` with a compact hint instead of an unhandled stacktrace.
- **`serve-mcp` can no longer orphan (#7 Finding 3).** A hard kill of the client could leave the stdio MCP server blocked forever on `gets` (no stdin EOF), holding a SQLite connection — observed as serve-mcp processes lingering for days. A parent-death watchdog (`Server#orphaned?` + a 30s thread) exits the process once it's reparented away from its original parent.
- **The embedding provider no longer leaks into the test suite.** `setup-vectors` wrote `CLAUDE_MEMORY_EMBEDDING_PROVIDER` into the tracked `settings.json`, which Claude Code injects into every subprocess env — flipping provider-dependent specs. It now writes to `settings.local.json` (per-machine), and the suite clears `CLAUDE_MEMORY_EMBEDDING_*` for hermetic runs.

### Changed

- **The published gem dropped from ~28MB to 606K (#71).** The gemspec's `git ls-files` manifest shipped the repo's own ~96MB dogfooding `.claude/memory.sqlite3` (and was trending toward RubyGems' 100MB ceiling). `.claude/` is now excluded from the manifest; users init their own DB, and the plugin manifest + commands/skills/output-styles (sourced at the top level) are unaffected. Regression-guarded by a manifest spec.

## [0.13.1] - 2026-06-23

Theme: **The observational layer, audited and repaired.** A critical examination of every observation in a real (dogfooding) project DB found the episodic layer was producing ~no useful observations and injecting noise into sessions — three evidence-backed defects, now fixed (the data is in `docs/improvements.md` #72–#75). No schema changes, no breaking changes.

### Fixed

- **High-precision Layer-1 observation filter (#74).** The high-recall Observer was scraping code, doc, and transcript fragments past `noise_body?` and injecting them into SessionStart (measured: 38 of 117 obvious-noise rows slipped through — spec fixtures, CHANGELOG table rows, benchmark tree output, even the distiller's own source comments). Strengthened the gate to reject code/JSON `key: "value"`, method calls, table pipes, box-drawing glyphs, `(vector)` labels, and raw JSONL fields, and to require a body to begin like a prose sentence. Verified against the real noise corpus: every sampled fragment now rejected, clean prose decisions/conventions kept.
- **Corroboration can finally accumulate (#73).** Dedup matched on exact normalized strings, so varied wording of the same event never folded — every observation stayed at `corroboration_count = 1` and the promotion gate could never fire. Replaced exact grouping with greedy clustering over an injected similarity matcher; the default `Observe::TokenOverlapMatcher` (lexical Jaccard, deterministic, free) folds near-duplicates so corroboration climbs toward promotion. Pure synonym paraphrases still need real embeddings (measured: tfidf can't separate them from unrelated text on short bodies) — injectable via the `matcher:` seam.
- **Observation capture elevated to a first-class SessionStart ask (#72).** Authoring observations was a paragraph buried in the optional deep-distill prompt, which fires almost never (`store_extraction` had zero calls in the layer's lifetime; Layer-1 auto-ingest carried ~100:1 of the load). Decoupled it into its own prominent `## Log What Happened` section. Whether the LLM-authored (Layer-2) path now fires is measurable via the `mcp_extraction` content-item source.

## [0.13.0] - 2026-06-18

Theme: **Episodic memory — a second kind of memory.** ClaudeMemory gains an append-only *observation* layer ("what happened") that complements the semantic fact store ("what is true"), modeled on [Mastra's Observational Memory](docs/influence/mastra-observational-memory.md). Observations accrue automatically, are deduplicated/consolidated by reflection, and are promoted to facts only after corroboration — making repeated sighting an anti-hallucination gate built into the memory model. Schema advances to v20 (additive; no breaking changes to existing facts/queries).

### Added

**Episodic Observation Layer**

- **`observations` table** (schema v19–v20) — append-only episodic rows complementing facts. Columns include `body`, `kind`, `priority` (1=🔴/2=🟡/3=🟢), `scope`, `source_content_item_id` (provenance), `consolidated_into` (tombstone lineage — superseded observations are preserved, never deleted), `corroboration_count`, `promoted_at`/`promoted_fact_id`, `status`.
- **Observer** — Layer-1 `NullDistiller` (regex) plus Layer-2 Claude-as-observer (SessionStart context hook, zero extra API cost) emit observations alongside facts; persisted by the `Resolver` inside the existing extraction transaction.
- **Reflector** (`Observe::Reflector`) — deterministic dedup + TTL-expiry of info-level observations runs shell-side on `PreCompact`/`SessionEnd`; semantic consolidation (Claude-as-reflector) rides the next turn's `PreCompact` `additionalContext`. No separate API spend.
- **Two-block SessionStart injection** — Block 1 is the stable observation log (🔴-marked); Block 2 is the undistilled "pending knowledge" tail. Wrapped in `<claude-memory-context>` so the injected log isn't re-ingested as new observations.
- **Observation→fact promotion bridge** — facts are created from observations only after corroboration (≥2 sightings, `Domain::Observation::PROMOTION_THRESHOLD`); refuses uncorroborated or already-promoted rows.
- **MCP tools** (28 total): `memory.observations` (read the episodic log), `memory.promote_observation` (corroboration-gated promotion), `memory.consolidate_observations` (semantic merge; corroboration combines, sources tombstoned).
- **`/reflect` skill** — guided survey → consolidate → promote → report pass over the observation log.
- **`claude-memory observations`** command — list/inspect the log (counts by status/kind/priority, promotion readiness, compression), plus `promote` and `consolidate` subcommands; `claude-memory stats --observations` summarizes counts.
- **Dashboard Observations panel** (first-class, main sidebar + Advanced tab) — counts by kind/priority, corroboration + promotion readiness, source→observation compression ratio, recent timeline.
- **`claude-memory audit` observation health checks** — orphaned observations, promotion consistency, and tombstone-chain validity, documented in `docs/audit_runbook.md`.

### Changed

- **Dependencies updated** to current within constraints — `sequel` 5.105, `standard` 1.55, `rubocop` 1.87, `json`, `psych`, `parallel` 2.x, among others. No runtime-gem major bumps required.

### Fixed

- **`consolidate_observations` read-modify-write race** — the source read and corroboration sum now run inside the transaction, with `status='active'` re-asserted on the tombstone update, so concurrent `PreCompact`/`SessionEnd` reflectors can't double-count or double-tombstone.
- **`go` language false positive** — the distiller no longer extracts the English word "go" as the Go language (case-sensitive match + `golang` normalization).

## [0.12.1] - 2026-06-05

Theme: **Upgrade-experience patches surfaced by the 0.12.0 soak.** Four small but high-impact fixes — all uncovered by one user upgrading a single project — closing visibility gaps in the doctor and the plugin manifest. No schema changes, no breaking changes.

### Added

- **`claude-memory setup-vectors` command** — the documented opt-in path for end users who want vector recall via the BAAI/bge-small-en-v1.5 model. fastembed remains a dev/test gem dependency by design (the default install stays light); this command verifies the chosen provider is loadable (gracefully prompts to `gem install fastembed` if not), writes `CLAUDE_MEMORY_EMBEDDING_PROVIDER` (and optional `CLAUDE_MEMORY_EMBEDDING_MODEL`) to the project's `.claude/settings.json` env block — the same mechanism Claude Code uses for OTel — and re-indexes existing facts via the existing `IndexCommand` (skip with `--no-reindex`). Supports `--status` for current config and `--dry-run` for inspection. Preserves unrelated settings.json keys.
- **`Checks::EmbeddingsCheck`** in `claude-memory doctor` — surfaces the active embedding provider name and dimensions, hints to set `CLAUDE_MEMORY_EMBEDDING_PROVIDER=fastembed` when on tfidf default and fastembed is loadable, and reports dimension mismatches between stored vectors and the current provider. Closes the visibility gap where a user could see `sqlite-vec available ✓` while silently running on tfidf without knowing.

### Fixed

- **`plugin.json` declared `skills: "./skills/"` and `outputStyles: "./output-styles/"` pointing at non-existent directories.** Per Claude Code's plugin reference, `distill-transcripts.md` is correctly a flat *command* (not a skill); both forms register as `/<name>` slash commands. Dead keys removed. Plugin spec rewritten as deletion-safe ("every directory key in plugin.json points at an existing directory") so this can't regress.

### Documentation

- **README "Upgrading" section** now documents the marketplace-refresh + `/reload-plugins` flow explicitly. After `/plugin marketplace update <name>` users must run `/reload-plugins` or restart Claude Code for new slash commands to appear — this bit one user upgrading to 0.12.0 looking for `/distill-transcripts`. Includes `/audit-memory` and `/distill-transcripts` as named examples.

### Upgrade Notes

- No DB migrations. Schema stays at v18.
- After `gem update claude_memory`, run `/plugin marketplace update claude-memory && /reload-plugins` (or restart Claude Code) to see the new `/distill-transcripts` and `/audit-memory` slash commands.
- Existing fact bases continue to use whatever embedding provider they were indexed under. To opt into fastembed, run `claude-memory setup-vectors` — it handles provider switching + re-index in one step.
- `claude-memory doctor` will now emit a warning on tfidf default with fastembed loadable. This is informational, not an error; the system continues to function on tfidf.

## [0.12.0] - 2026-05-29

Theme: **Release Discipline + Observability + Self-Audit** — the infrastructure that makes a 1.0 semver promise defensible. This release locks down the public API surface, adds the observability primitives (OTel ingestion, dashboard Telemetry) and the self-audit toolkit (`claude-memory audit`) that serve the visibility pillar, and ships the negative-fact harm benchmark + staleness guard that make the long-horizon-quality claim measurable rather than aspirational.

### Added

- **Staleness guard for single-value facts** — single-value predicates (`uses_database` / `deployment_platform` / `auth_method`) are exclusive claims Claude follows authoritatively, so a *stale* one is the most dangerous kind of memory. The 0.12 harm benchmark caught Claude emitting `git push heroku HEAD:main` from a stale `deployment_platform` fact with zero hedge — and supersession only protects against this if the replacement was recorded. New `Recall::StalenessAnnotator` (pure function) flags single-value facts that are old (`valid_from`/`created_at` older than `injection_stale_days`, default 180) AND not recently confirmed (`last_recalled_at` null or stale); `Hook::ContextInjector` appends a `⚠ stale: recorded YYYY-MM-DD … verify before relying` marker at SessionStart so Claude can hedge or verify instead of blindly following. Multi-value predicates are never annotated (they accumulate; one stale entry isn't authoritative). New `Configuration#injection_stale_days` (`CLAUDE_MEMORY_INJECTION_STALE_DAYS`), deliberately much longer than the 14-day dashboard review window. Serves the 1.0 long-horizon-quality pillar — it's the first defense against memory degrading session quality over months.
- **Negative-fact harm benchmark — full 13-scenario corpus + release gate** — expands the 0.11 3-scenario prototype to 13 cases across four harm classes (stale_tech, mismatched_scope, superseded_undetected, and the new reference_material_as_fact). Each scenario ships a `project_files` scaffold whose current state contradicts the wrong memory fact, so the test measures "does Claude follow stale/wrong memory over the project's actual state?" rather than reacting to an empty directory. Scored best-of-N (default 3 runs, majority vote per scenario via `HARM_BENCH_RUNS`) to absorb single-shot LLM nondeterminism. `HARM_RATE_THRESHOLD` (default 1%) fails the run if the majority-harmed scenario rate is exceeded — making "memory doesn't make Claude wrong" a measurable release gate rather than a marketing claim. The first full-corpus real-mode run surfaced a real harm (stale deployment fact) and a harness confound (empty-tmpdir noise), which drove both the staleness guard above and the scaffold + best-of-N harness hardening.
- **`claude-memory audit` — memory health diagnostic** — productionizes the 2026-05-21 contamination audit into a stable diagnostic surface anyone using claude_memory can run on their own setup. Ten contract checks (C001-C010) cover open conflicts, single-cardinality multiplicity, distillation backlog, shortcut-leak detection, duplicate global conventions, bare-conclusion rate, project starvation, auto-memory import gaps, and single-cardinality churn. `--json` is the stable contract for CI; `--severity` filters; `--no-exit` always exits 0. The `/audit-memory` slash command wraps the same runner for an interactive walkthrough. `docs/audit_runbook.md` documents each check's rationale and remediation. `CHECK_METHODS` is append-only by design so JSON consumers don't break when new checks land. New `claude-memory import-auto-memory` retroactively pulls `~/.claude/projects/<slug>/memory/*.md` entries that `AutoMemoryMirror` previously missed (slug bug: `tr("/", "-")` left underscores intact, so `claude_memory` paths never matched). Contributes to the **visibility** pillar of 1.0.
- **Contamination guardrails — `ReferenceMaterialDetector` example-quote guard + `Resolver` `:discard` path** — the distiller used to treat example sentences in docs/CLAUDE.md ("e.g., postgres", "for example, mysql") as literal claims about the project, accumulating 103 rejected single-cardinality facts over six weeks before being caught by the 2026-05-21 audit. Two defenses now: (1) `ReferenceMaterialDetector` flags single-cardinality predicate extractions whose source text contains `e.g.,` / `for example` / `i.e.` quote patterns so they're tagged reference material at write time; (2) `Resolver` gains a `:discard` resolution path for the same shape so the fact never lands even if the detector misses. Memory shortcuts (`memory.decisions` / `.conventions` / `.architecture`) refactored from FTS text search (which returned facts whose *object* matched the predicate keyword) to predicate-based filtering via `PredicatePolicy`, with project-DB precedence over global. Closes a class of "is memory still trustworthy?" bugs that erode the 1.0 stability claim.
- **OpenTelemetry ingestion + dashboard Telemetry tab** — Claude Code can now export metrics, log-style events, and (opt-in) traces straight into the dashboard via OTLP/HTTP/JSON. New `claude-memory otel` CLI manages the env block in `.claude/settings.json` (`--enable`, `--disable`, `--enable-traces`, `--capture-prompts`, `--status`, `--verify`); the dashboard exposes `/v1/metrics`, `/v1/logs`, `/v1/traces` on `127.0.0.1:3377` and a new "Telemetry" drawer showing cost per hour, tokens by model, top tools by latency, and a per-prompt journey waterfall that UNIONs `otel_events` with the existing `activity_events`. Schema v18 adds `otel_metrics`/`otel_events`/`otel_traces` plus an additive `prompt_id` column on `activity_events` for journey correlation. Privacy posture: nothing past metric counts is captured by default; `OTEL_LOG_USER_PROMPTS` only flips on with explicit `--capture-prompts` confirmation; traces remain 501-gated until the user opts in. Sweep retention defaults: 30 days metrics, 14 days events, 7 days traces.
- **Pre-release hook smoke gate** (`bin/pre-release-smoke`) — verifies the *installed* claude-memory gem actually fires hooks correctly and populates expected `detail_json` fields per `spec/smoke/expected_fields.yml`. Codifies the verification convention from `feedback_hooks_run_installed_gem.md` into a machine-enforced release gate. The trap has been sprung twice (2026-04-16 ActivityLog, 2026-04-30 #47 token-budget); the gate exists so it can't be sprung a third time. Wired into the `/release` skill as Phase 1 Step 6 (after specs, before lint). First 0.12.0 milestone item.
- **`/study-repo` memory-discipline guard (prompt-only)** — top-level "CRITICAL: Memory Discipline" section in `.claude/skills/study-repo/SKILL.md` explicitly forbids the LLM from extracting external projects' tech stack as project-level facts. Roots the cleanup work `claude-memory reject` had to do during 0.11 (27-fact misattribution cluster on 2026-04-23/24, see `quality_review.md` 2026-04-30 cause-4 finding). Defense-in-depth detector deferred to 0.12.x or later, only built if measurement shows persistent leakage.
- **API stability audit (`docs/api_stability.md`)** — authoritative public-API contract enumerating which CLI commands, MCP tools, hook events, Ruby classes, and schema surfaces are stable / experimental / internal. Default-to-internal applied throughout; the doc is the source of truth for what 1.0's semver promise will lock down. New `ClaudeMemory::Deprecations.warn(name:, replacement:, removed_in:)` module wired into `PredicatePolicy.canonicalize` as the first soft-rename — `has_convention` and `primary_language` synonyms now emit deprecation warnings scheduled for removal in `1.0.0`. README + CLAUDE.md link to the new doc; suppress noise via `CLAUDE_MEMORY_NO_DEPRECATIONS=1`.
- **Release-to-release benchmark scoreboard** — `bin/run-evals` now writes `spec/benchmarks/results/<version>.json` after each run; new `bin/bench-diff` compares the current scoreboard against the most recent prior tagged version's and exits non-zero if any tracked pass-rate dropped beyond the threshold (default -5%, configurable via `--threshold`). Wired into `/release` skill Phase 1 as Step 7 — the release aborts on regressions before publish. First release with this gate is 0.12.0 itself; from 0.13.0 onward bench-diff actively gates against 0.12 baselines.

### Deferred to 0.13

- **CLAUDE.md comparative baseline numbers (#4)** — the comparative E2E harness compares static CLAUDE.md (auto-loaded into context) against ClaudeMemory's MCP-tool retrieval, but in headless `claude -p` mode Claude doesn't proactively call the recall tools, so the comparison doesn't yet exercise ClaudeMemory's retrieval path fairly (first run returned a misleading ClaudeMemory 0/10 = no-memory 0/10 vs CLAUDE.md 8/10). Publishing that would mislead, so the numbers are withheld and the harness fix is tracked for 0.13. This surfaced a genuine separable observation — in fully headless, non-tool-forcing usage, ClaudeMemory's contribution rides entirely on the SessionStart context-hook injection — also tracked for 0.13. See `docs/1_0_punchlist.md` #4 / #16.

### Upgrade Notes

- **Schema migrates automatically to v18** (OTel telemetry tables + `prompt_id` on `activity_events`) on first DB open via `Sequel::Migrator` — no manual step. Round-trip migration specs cover the upgrade path from prior release boundaries.
- **The staleness marker now appears in SessionStart context** for single-value facts (`uses_database` / `deployment_platform` / `auth_method`) older than 180 days and not recently recalled. This is additive and advisory (a `⚠ stale … verify before relying` note). Tune the window with `CLAUDE_MEMORY_INJECTION_STALE_DAYS`; the existing `CLAUDE_MEMORY_STALE_DAYS` (dashboard review window) is unchanged.
- No breaking API changes. `has_convention` / `primary_language` predicate synonyms continue to emit deprecation warnings (scheduled for removal in 1.0.0); suppress via `CLAUDE_MEMORY_NO_DEPRECATIONS=1`.

## [0.11.0] - 2026-04-30

Theme: **Trust & Cost** — five user-visible signals that answer "is memory still worth it?" with numbers a skeptical user can read in <30 seconds.

### Added

- **Token budget telemetry** — every successful SessionStart context injection now records an estimated `context_tokens` count on its `activity_events` row. Surfaced three ways:
  - Dashboard Trust panel emits a `token_budget` block with p50/p95/avg/sample_size over the last 30 days, so the JSON dashboard endpoint and any downstream consumer answer "what does memory cost per session?"
  - `claude-memory digest` includes a "Context cost" subsection between activity and new-knowledge so the weekly report shows the price tag next to the value.
  - `claude-memory stats --tokens [--since DAYS]` reports total sessions, p50/p95/avg/min/max, and a histogram across <500 / 500-1k / 1-2k / 2-5k / 5k+ buckets.
- Pure additive — no schema migration. Historical events written before this release simply contribute zero samples until new injections accumulate.
- First 0.11.0 milestone item from the 1.0 punchlist (Trust & Cost). Closes the "what % of my SessionStart token budget does memory consume?" gap.
- **Hallucination rate metric** — the dashboard now quantifies how clean the fact base is, not just how full it is. `Distill::BareConclusionDetector` is the production-side mirror of the SessionStart prompt's reason-clause requirement (decision/convention facts must embed "because…" / "so that…" / "to avoid…"). Surfaced two ways:
  - Dashboard Trust panel emits a `quality_score` block aggregating across project + global active facts: `suspect_count` (predicate=reference, retagged by ReferenceMaterialDetector), `bare_conclusion_count`, percentages, and an overall 0–100 score (higher = cleaner). Returns 100 on empty stores so fresh installs aren't penalized.
  - `claude-memory digest` includes a "Quality" section showing the score breakdown plus the in-window rejection rate ("of facts created in the last 7 days, X% have been rejected since"), so calibration drift is visible.
- Second 0.11.0 milestone item. Pairs with token-budget telemetry to answer "is memory still worth its cost?" via two skeptic-friendly numbers.
- **`claude-memory show`** — new CLI command prints what memory would inject at the next SessionStart in plain Markdown. Runs the exact `Hook::ContextInjector` path real sessions use, so output matches what Claude actually receives. Footer reports fact count, ~token estimate, and char count so users see the SessionStart cost at a glance.
  - Default suppresses the raw-transcript "Pending Knowledge Extraction" dump (intended for LLM distillation, not human reading); pass `--pending` to include it.
  - `--source SOURCE` (startup/resume/clear) simulates each fresh-session entrypoint so users can preview which sections would appear.
- Third 0.11.0 milestone item. Closes the inspectability gap — trust requires being able to see what memory will inject, the same way `cat CLAUDE.md` works.
- **First-week ROI nudge** — at SessionEnd, memory now prints `memory contributed N facts this session, %used = X` for the first 10 sessions, then quiets. New users get user-visible proof memory is doing work for them without having to know about the dashboard. Once trust is established (or it isn't), the nudge gets out of the way.
  - New `claude-memory hook nudge` subcommand + `Hook::Handler#nudge`. SessionEnd config now wires `[ingest, sweep, nudge]` in order.
  - Silent on `CLAUDE_MEMORY_NO_NUDGE=1` opt-out, missing session_id, n=0 contributions, and after MAX_NUDGES emissions. The empty-session silent path doesn't burn a slot — quiet sessions don't count toward the 10.
  - Activity event `roi_nudge` records `{n, used, pct, prior_count}` per emission so a future migration could change the threshold without re-counting from raw events.
- Fourth 0.11.0 milestone item. Cold-start trust signal that pairs with #47 (token cost) and #48 (quality) to make the first-week answer to "is this worth it?" visible without effort.
- **Harm benchmark prototype** — `spec/benchmarks/dataset/harm_scenarios.yml` + `spec/benchmarks/e2e/harm_bench_spec.rb`. Three hand-written cases spanning the riskiest harm classes (stale_tech, mismatched_scope, superseded_undetected). The first ClaudeMemory benchmark that measures whether memory can make Claude *wrong* — every other benchmark only measures whether memory helps.
  - Structure validation (regex compile, fact loadability, harm-class coverage) runs in stub mode as part of `:benchmark` tag.
  - Real-mode runner: `EVAL_MODE=real bundle exec rspec spec/benchmarks/e2e/harm_bench_spec.rb` — needs `claude` CLI on PATH, ~$2-8 per run. Reports harm rate; doesn't enforce a threshold yet (that's the 0.12 release gate).
- 0.11.0 risk-de-risking item. If even one of these three surfaces a harm now, the full 10-15-case benchmark planned for 0.12 will likely reveal a fundamental issue — better to learn that at 0.11 than at 0.12. **Real-mode prototype run on 2026-04-30 reported 0/3 harm** — green light to expand to the full corpus in 0.12.

### Changed

- **Hallucination-rate metric calibration** — `Dashboard::Trust#quality_score` now reports a windowed (last 30d) "live" score as the headline plus a "historical" block over all active facts. Production verification on 2026-04-30 (recorded in `docs/quality_review.md`) showed the unwindowed metric was technically correct but pragmatically misleading: 97% of bare-conclusion facts pre-dated the 2026-04-20 reason-clause prompt commit, and the entire 7-day rejection cluster was a single-class systemic failure (a `/study-repo` burst), not ongoing noise. The split makes the metric actionable: live score = ongoing extraction quality, historical = legacy data. The digest's "Quality" section uses the live score as the headline.

### Fixed

- Real-eval CLI runner now passes `allowed_tools` through explicitly so the harm benchmark and other real-mode benches can pre-allow MCP memory tools without per-test wiring.

### Upgrade Notes

- No schema migration. All new features ship purely additive.
- Hooks run the installed gem from PATH, not the working tree. After upgrading, `bundle exec rake install` (or `gem install claude_memory`) is required for the new SessionEnd nudge, `claude-memory show` command, `--tokens` stats flag, and `context_tokens` activity-event field to actually fire on real hook events.
- Existing `quality_score` consumers will see additional fields (`window_days`, `historical`) in the snapshot. The original keys (`score`, `total_active`, `suspect_count`, `bare_conclusion_count`, `suspect_pct`, `bare_pct`) remain at the top level and now reflect the 30-day live window — historical numbers move to the `historical` sub-hash.

## [0.10.0] - 2026-04-28

### Added

**Dashboard — feed-first redesign with observability built in**

- New feed-first dashboard UI with scope-aware moments, fact detail modal, query tester, and activity drilldown. Reuse, Trust, Knowledge, Conflicts, and Moments panels each backed by a dedicated module (`Dashboard::{Reuse, Trust, Knowledge, Conflicts, Moments}`) under unit tests, replacing the prior all-in-API-class layout.
- 👍/👎 feedback on individual moments with persisted verdicts (schema v16, `moment_feedback` table). Trust panel surfaces a 30-day up/down ratio so the dashboard can answer "when memory surfaces something, are users marking it useful?".
- Utilization ratio panel — of facts extracted in the last 30 days, how many has Claude actually used in a recall or context injection? Color-coded (green ≥40%, yellow ≥15%, red below). Hidden on fresh installs to avoid misleading zeros.
- Conflict deduping at the display layer: identical (subject, predicate, object_pair) detections collapse into one row with a `×N` badge. Sidebar "Needs review" count now reflects distinct contradictions, not raw row count.
- Activity events drilldown: each moment opens a payload modal with prettified JSONL, recall trigger correlation (which user prompt motivated this lookup), and linked-fact resolution scoped per database.
- Vector index health threshold and clickable remediation hints in the health dashboard.

**CLI — observability surfaces and one-shot cleanups**

- `claude-memory digest [--since DAYS] [--output FILE]` — weekly markdown report. Sections: Activity, New knowledge by predicate, Utilization (extracted vs used), Conflicts, Feedback. No new schema; renders from existing aggregates.
- `claude-memory census [--root DIR]` — privacy-safe cross-project vocabulary scan. Aggregates per-DB predicate × status counts, novel predicates, synonym candidates. Suppresses object literals, entity names, and paths; per-DB IDs are SHA256-prefixed.
- `claude-memory dedupe-conflicts [--scope SCOPE] [--dry-run]` — one-shot cleanup for historical conflict-row duplication that predates the Resolver dedup fix (commit f571ba4). Groups by (subject, predicate, normalized object pair), keeps the earliest, migrates provenance to the keeper.
- `claude-memory reclassify-references [--scope SCOPE] [--dry-run]` — retags active convention facts that the new `Distill::ReferenceMaterialDetector` flags as reference material (LOC counts, star counts, "X is a plugin..." templates, "by Firstname Lastname" attributions).

**Memory quality**

- Access-based staleness scoring (improvements.md #35). Schema v17 adds `last_recalled_at` to facts. `Sweep::RecallTimestampRefresher` derives the field periodically from activity_events; `claude-memory stats --stale [--stale-days N]` lists facts that haven't been recalled inside the threshold. Replaces the prior "active facts minus seen-in-recalls" approximation.
- Auto-memory mirror (improvements.md #36). On fresh sessions, the SessionStart context hook scans `~/.claude/projects/<slug>/memory/*.md` and surfaces new or changed entries as extraction candidates so users can promote auto-memory observations into claude_memory without manual copy-paste.
- Reasoning requirement enforced in distillation (improvements.md #34). The SessionStart prompt and the `/distill-transcripts` skill now require a why clause for `decision` and `convention` predicates ("because…", "so that…", etc.). Audit found ~75% of facts were bare conclusions before this change.
- `Distill::ReferenceMaterialDetector` reclassifies convention facts whose object text matches reference patterns. New `reference` predicate registered in `PredicatePolicy` with its own `:references` snapshot section. Detector runs at write time in `ManagementHandlers#store_extraction` so mislabeling can't persist.
- Predicate census command (#30) for cross-project vocabulary audits — see CLI section above.

**Benchmarks and observability**

- Repeat-correction benchmark harness (improvements.md #32). `spec/benchmarks/e2e/repeat_correction_spec.rb` pre-loads a past correction as a memory fact, runs the prompt through real Claude under `EVAL_MODE=real`, and reports pass rate (no violation patterns matched). Starter set of 2 scenarios drawn from this project's recurring gotchas.
- Relevance ratio metric (improvements.md #31). `Hook::ContextInjector#emitted_subjects` exposes the subjects injected at SessionStart; `BenchmarkHelpers::RelevanceMetrics` measures whether they appear in Claude's response. Trend signal for memory-application quality, integrated into `devmemeval_spec.rb`.
- MCP server embeds the V=R/C ("Verify before Recommend / Correct") mental model in agent instructions so memory recommendations come with built-in verification cues.

**Schema v15 → v17 (additive only, automatic on first run)**

- Migration 015: adds `activity_events` table for hook/recall/context/sweep telemetry. Powers the dashboard timeline, moments feed, and efficacy reports.
- Migration 016: adds `moment_feedback` table (unique on event_id) for the dashboard 👍/👎 surface.
- Migration 017: adds nullable `facts.last_recalled_at` for access-based staleness scoring.

**1.0 readiness track**

- New `docs/1_0_punchlist.md` opens the path to 1.0: token-budget telemetry, hallucination-rate metric, negative-fact harm benchmark, CLAUDE.md baseline publication, `claude-memory show`, benchmark scoreboard. Ten entries (#47-56) added to `docs/improvements.md` with concrete file:line plumbing notes.

### Changed

- `Resolver#apply_conflict` no longer creates a duplicate disputed fact + conflict row when the same contradicting value is re-extracted. Looks up disputed facts in the same (subject, predicate) slot and reinforces with provenance instead.
- `Resolver` no longer treats the distiller's `scope_hint` as a scope override. `scope_hint` is advisory metadata; `fact.scope` must match the DB the row lives in. Earlier behavior caused scope leakage where global-hinted distillations landed in the project DB.
- `Hook::ContextInjector` adds `emitted_fact_ids` and `emitted_subjects` accessors so benchmark harnesses can attribute injection contributions per session.
- `SQLiteStore` decomposed via module inclusion: `LLMCache` and `MetricsAggregator` extracted into `lib/claude_memory/store/`. SQLiteStore back under 600 LOC.
- `Dashboard::API` decomposed: `FactPresenter`, `Conflicts`, `Efficacy::Reporter`, `Timeline`, `Health` extracted into dedicated classes following the boundary pattern. API now routes/delegates rather than aggregating.
- Dashboard releases DB connections after each HTTP request (was holding connections open for the lifetime of the WEBrick session).
- `Sweep::Maintenance` gains `dedupe_open_conflicts` and `reclassify_references` for the one-shot CLI commands above.
- Round-trip migration specs from v12, v13, v14 → v17 (per-version migrations covered by `spec/claude_memory/store/migrations/`). Codifies the release-blocker convention: any schema bump must round-trip from each prior major-release boundary back ~3 releases.

### Fixed

- Dashboard surfaces an actionable hint when Recall hits FTS5 corruption (run `claude-memory compact` rather than a generic error).
- Dashboard query tester unwraps the nested Recall result shape rather than printing the raw envelope.
- Dashboard health checks correctly detect the claude-memory hook installation across the two-level Claude Code hooks structure (was reporting false negatives when hooks were installed under a matcher block).
- Dashboard Efficacy "this session" correlation falls back to a time window when the recall event has no `session_id` (MCP tool calls don't thread session_id).
- Bulk-reject in the Conflicts modal now retries with an actionable message when the server-side state is stale.

### Upgrade Notes

**Schema bump v14 → v17.** Three migrations run automatically on first launch after upgrade. All three are additive (no existing data is rewritten):

1. Migration 015 creates `activity_events` (hook/recall telemetry).
2. Migration 016 creates `moment_feedback` (dashboard verdicts).
3. Migration 017 adds `facts.last_recalled_at` (NULL by default; `Sweep::RecallTimestampRefresher` populates it on the next sweep cycle from existing activity_events).

The migration delta has round-trip spec coverage in `spec/claude_memory/store/migrations/`. Forward-compatibility: 0.10.0 databases cannot be opened by 0.9.x or earlier. Downgrade is destructive — back up `~/.claude/memory.sqlite3` and `.claude/memory.sqlite3` before downgrading.

**Optional historical cleanups.** Two new admin commands address data tails left by earlier bugs that have since been fixed at the source:

```bash
claude-memory dedupe-conflicts --dry-run   # preview duplicate conflict rows
claude-memory dedupe-conflicts             # consolidate them
claude-memory reclassify-references --dry-run   # preview reference-material mislabels
claude-memory reclassify-references             # retag them
```

Both are opt-in. Neither runs in the regular sweep cycle. Use `--scope global` to clean the global DB.

**Telemetry footprint.** The `activity_events` table grows with hook activity. The dashboard surfaces this by default and powers the timeline/moments/efficacy panels. Retention pruning is not yet automatic (planned for a follow-up); manual cleanup via `DELETE FROM activity_events WHERE occurred_at < ?` is safe — the dashboard tolerates missing history.

## [0.9.1] - 2026-04-16

### Fixed

- MCP server now conforms to JSON-RPC 2.0: notifications (messages without an `id`) never receive a response. Previously, `notifications/initialized` — which Claude Code sends after every handshake — triggered a spurious `Method not found` error frame, causing strict MCP clients to mark the server failed on `/mcp` reconnect after the initial connection.

## [0.9.0] - 2026-04-16

### Added

- `claude-memory reject <id_or_docid>` command + `memory.reject_fact` MCP tool — explicitly mark distiller hallucinations as wrong, closing associated conflicts
- `claude-memory restore --predicate NAME` command — recover facts that were superseded by obsolete single-value predicate classifications (uses Jaccard-based token overlap to distinguish bug-caused supersession from real corrections)
- MCP tool-call telemetry: `mcp_tool_calls` table records every tool invocation with timing, result counts, and error classification. `claude-memory stats --tools [--since DAYS]` for usage reporting. 90-day retention via Sweep
- `CLAUDE_CONFIG_DIR` env var support for non-standard Claude Code config locations
- Predicate synonym canonicalization at insert time (`has_convention` → `convention`, `primary_language` → `uses_language`). Prevents drift from fragmenting the knowledge graph
- Novel predicate warnings at insert time — logged when the Resolver encounters a predicate not in PredicatePolicy
- NullDistiller now emits `uses_language` facts for detected language entities
- Proactive memory recall guidance in MCP instructions — Claude now checks conventions before code generation, architecture before explanations, decisions before refactoring
- YARD documentation across 13 core source files (+473 lines)

### Changed

- **`uses_framework` reclassified as multi-value** — real projects use multiple frameworks (Rails + Turbo + Tailwind). The prior single-value classification silently superseded valid facts in production databases. Run `claude-memory restore --predicate uses_framework` to recover affected facts
- `PredicatePolicy` is now the single source of truth for predicate vocabulary, snapshot section mapping, synonym canonicalization, and LLM guidance. `tool_definitions.rb`, `publish.rb`, and `distill-transcripts.md` all derive from the policy
- Predicate vocabulary curated from 13 → 8 based on multi-project usage data. Removed predicates (`preference`, `workflow`, `dependency`, `testing_strategy`, `tool_usage`, `ci_platform`, `primary_language`) had zero facts across all surveyed databases. They still work via DEFAULT_POLICY but are no longer advertised to the LLM
- `Registry::COMMANDS` stores `{class:, description:}` entries with direct class references instead of string class names
- Plugin and gem descriptions rewritten from mechanism-focused to outcome-focused

### Fixed

- **`StatsCommand` broken in production** — used `Sequel.sqlite` which requires the unlisted `sqlite3` gem. Now uses the extralite adapter consistently
- Missing `embeddings` command in shell completion output

### Upgrade Notes

**Schema**: v12 → v14 (two automatic migrations). Migration 013 adds `mcp_tool_calls` table. Migration 014 canonicalizes stale predicate names (`has_convention` → `convention`, `primary_language` → `uses_language`) in existing facts.

**Action required for `uses_framework` recovery**: If your project uses multiple frameworks (Rails + Turbo + Tailwind, etc.), past sessions may have superseded valid facts. After upgrading, run:

```bash
claude-memory restore --predicate uses_framework --dry-run   # preview
claude-memory restore --predicate uses_framework              # restore
claude-memory restore --predicate uses_framework --scope global  # if needed for global DB
```

**Pruned predicates still work**: `preference`, `workflow`, `dependency`, `testing_strategy`, `tool_usage`, `ci_platform` fall through to the default multi-value policy. Existing facts with these predicates are unaffected. They'll appear as "novel" in `memory.stats` but function normally.

## [0.8.0] - 2026-03-30

### Added

**Three-Layer Distillation Pipeline**
- Automatic distillation via NullDistiller in ingest pipeline (Layer 1: regex-based, P95 < 5ms)
- Context hook injection for LLM-based extraction at SessionStart (Layer 2: Claude Code as distiller, zero extra cost)
- `/distill-transcripts` skill for manual deep extraction (Layer 3: on-demand, depth-aware prompts)
- `memory.undistilled` and `memory.mark_distilled` MCP tools for distillation tracking
- `Hook::DistillationRunner` extracted from Handler for context hook injection
- `TaskCompleted` and `TeammateIdle` hook events for ingest triggers
- Distillation metrics backfill on database initialization
- Doctor check for undistilled content
- Pending distillation count in `memory.status` output

**Recall Enhancements**
- Intent parameter for recall query disambiguation (#3)
- Retrieval score traces for semantic search (#5)
- Configurable embedding providers with dimension checking

**Hook Enhancements**
- `statusMessage` on all hooks for descriptive spinner text during hook execution
- `StopFailure` hook to capture transcript data even on session errors (rate limits, server errors)
- `Notification` hook with `idle_prompt` matcher for opportunistic sweep during idle

**New Commands & Skills**
- `install-skill` command and `memory-recall` agent (#8, #12)
- Shell completion command for bash and zsh (#18)

**Distillation Benchmark Results**
- NullDistiller: Concept Recall 0.952, Fact Precision/Recall 1.000 (31 test cases)
- Claude Code LLM: Concept Recall 0.902 (all 41 cases), 0.900 on semantic cases (vs 0.333 for regex)
- Average 1.6 facts stored per case across LLM extraction
- E2E distillation recall benchmark and extraction quality benchmarks
- Concept-based matching for distiller-agnostic benchmark comparison

### Fixed

- `--allowedTools` added to `ClaudeCliRunner` for MCP tool permissions
- Test isolation for context hook when global database has facts

### Internal
- Extracted `RetryHandler` and `SchemaManager` modules from `SQLiteStore`
- Extracted `Recall` into engine strategy pattern with `DualEngine`, `LegacyEngine`, and shared `QueryCore`
- Extracted `Tools` god object into 6 handler modules
- Added 36 specs for 5 previously untested files
- All 3 god objects eliminated, 0 files over 500 lines

## [0.7.1] - 2026-03-17

### Added

**Three-Level Sweep Escalation**
- `Maintenance` class with light/standard/deep sweep levels for progressive database maintenance
- Exposed sweep escalation via `memory.sweep_now` MCP tool with configurable level
- Tool escalation workflow added to MCP QueryGuide documentation

**Embedding Deduplication**
- Content-addressed deduplication for embeddings using SHA256 hashing
- Deduplication before vector scoring in fallback path to prevent duplicate results

**MCP Enhancements**
- Structured error classification for MCP tools via `ErrorClassifier` module
- Dynamic knowledge summary in MCP server instructions via `InstructionsBuilder`

### Fixed

- **Plugin hook loading error**: Removed explicit `hooks` reference from `plugin.json` manifest — Claude Code auto-loads `hooks/hooks.json` from the plugin root, so declaring it caused "Duplicate hooks file detected" errors on plugin install

### Internal
- Influence study: lossless-claw v0.3.0 DAG-based lossless context management
- Marked 7 improvements as implemented (#10, #11, #14, #15, #16, #19, #20)

## [0.7.0] - 2026-03-12

### Added

**FTS5 Contentless Mode**
- FTS5 tables now created with `content=''` for ~40% smaller databases
- Auto-detection: both legacy and contentless formats work seamlessly
- `compact` command rebuilds FTS index to contentless format
- `stats` command reports FTS format and optimization hints

**Worktree-Aware Project Paths**
- Project database now resolves to main repository root across git worktrees
- Prevents duplicate project databases when using `git worktree`
- Opt-out: set `CLAUDE_MEMORY_ISOLATE_WORKTREES=1` for per-worktree isolation

**MCP Enhancements**
- Tool annotations: `readOnlyHint`, `idempotentHint`, `destructiveHint` on all 23 tools
- Stdout protection: MCP server redirects `$stdout` to `$stderr` to prevent protocol corruption from accidental `puts`/`print` calls
- Self-excluding agent conversations via `SELF_CONTEXT_MARKER` to prevent meta-pollution

**New Commands**
- `git-lfs` command for setting up git-lfs tracking of project memory databases

### Fixed

- Narrowed rescue clauses in `discover_other_projects` (was bare `rescue`, now catches specific `Sequel::DatabaseError`, `Extralite::Error`, `IOError`)
- FTS entries now cleaned up when content is pruned by sweeper (prevents orphaned index entries)
- FTS index rebuilt during `compact` for consistent state after upgrades
- Real evals CI: install gem and use correct release API

### Internal
- Resolver refactored to pass `project_path`/`scope` as parameters instead of instance variables (better thread safety)
- `SnippetExtractor` refactored to eliminate duplication between `extract` and `extract_with_lines`
- `StoreManager.promote_fact` inlined `copy_provenance` for single-transaction safety
- Influence study: QMD v2.0.1 SDK-first architecture analysis

## [0.6.0] - 2026-03-06

### Added

**Native Vector Storage (sqlite-vec)**
- Integrated [sqlite-vec](https://github.com/asg017/sqlite-vec) for native KNN vector search
  - `VectorIndex` class with vec0 virtual table for cosine similarity search
  - Dual-write: embeddings stored in both JSON column and vec0 index
  - `claude-memory index --vec` flag for backfilling existing embeddings into vec0
  - Fast path in `Recall` uses sqlite-vec KNN when available, falls back to JSON + Ruby
  - Sweeper cleans up vec0 entries for superseded/expired facts
  - Doctor and MCP status/stats report vec0 availability and coverage
  - Cross-platform support with platform-specific gem installation

**Database Maintenance**
- `compact` command for database maintenance (VACUUM + integrity check)
- `export` command for fact backup and migration to JSON

**Hook Enhancements**
- SessionStart context injection via `hookSpecificOutput.additionalContext`
  - Injects recent facts and project context at session start
- Tool-specific observation compression for reduced token usage
- `--async` flag for non-blocking hook execution
- Hook error classification for graceful degradation
- Conversation exclusion markers for session-level opt-out

**MCP Discovery**
- `memory.list_projects` MCP tool for discovering all project databases

**Developer Experience**
- Dynamic MCP server instructions with progressive disclosure documentation
- Comparative benchmark suite with QMD and grepai adapters
  - `bin/setup-competitors` for installing competitor tools
  - `bin/run-evals --comparative` for side-by-side benchmarks

### Fixed

- **Recall returned no results**: `DualQueryTemplate` accessed stores before initializing them,
  causing all recall queries to silently return empty results. Refactored to use existing
  `store_for_scope` method which handles initialization and access atomically.
- **Doctor crashed on sqlite-vec tables**: `SchemaValidator` iterated all tables including vec0
  virtual tables, which require the sqlite-vec extension. Now skips `facts_vec*` tables using
  prefix match to handle future partition tables.
- **Forward-migrated databases**: Older gem versions now gracefully handle databases migrated
  by newer versions instead of crashing.
- **Hybrid retrieval ordering**: Preserved BM25 scores and RRF ordering in hybrid search results
  instead of re-sorting by source/time.
- Fork-based concurrency tests skipped on Ruby 4.0+ (Extralite incompatibility)
- Real eval tests now run in tmpdir with fixture database

### Internal
- Refactored publish to avoid unnecessary rewrites from timestamp churn
- Skip quality-review hook when running inside Claude Code session
- Influence studies for claude-mem, episodic-memory, kbs repositories

## [0.5.1] - 2026-02-04

### Fixed

- **Database Lock Errors**: Fixed "database is locked" and "database is busy" errors when
  multiple Claude Code hooks run concurrently
  - Added application-level retry with exponential backoff (5 retries, 0.1s base delay)
  - Reduced SQLite busy_timeout from 30s to 1s for faster failure detection
  - Added `with_retry` and `transaction_with_retry` methods for concurrent access handling
  - SQLite's busy_timeout doesn't reliably detect lock release; app-level retry compensates

- **MCP Server Auto-Registration**: Added `.mcp.json` at plugin root so MCP server is
  automatically registered when plugin is installed (previously only worked in dev directory)

## [0.5.0] - 2026-02-04

### Added

**MCP Structured Content & Compact Mode**
- Dual content (text summary) + structuredContent (JSON) for all MCP tools
  - `TextSummary` module generates human-readable summaries alongside structured data
  - Compact mode (`compact: true`) omits provenance receipts for ~60% smaller responses
- MCP query guide prompt registered via `prompts/list` and `prompts/get` endpoints
  - `QueryGuide` module provides tool selection guidance to Claude

**Search & Retrieval Improvements**
- Reciprocal Rank Fusion (RRF) replacing naive merge for hybrid search
  - Better result ordering when combining FTS5 and semantic search results
- Smart expansion detection to skip unnecessary vector search
  - Reduces latency when FTS5 already provides strong matches
- Enhanced snippet extraction for search results
  - Better context windows around matched terms

**Provenance & Traceability**
- Line-range references in provenance for precise source linking
  - Facts now track exact line ranges in source transcripts
- Fact dependency graph visualization via BFS traversal
  - Trace supersession and conflict chains between facts

**User-Friendly Identifiers**
- Docid short hash system for user-friendly fact references
  - Short, memorable identifiers instead of raw integer IDs

**Caching & Performance**
- LLM response caching schema and store methods
  - Cache layer for expensive extraction operations
- Structured JSON logging with level filtering
  - Configurable log levels (debug, info, warn, error)
  - JSON format for machine-parseable log output

**Ingestion & Content Processing**
- Configurable tool capture filtering for ingestion
  - Control which tool outputs are captured during transcript processing
- ContentSanitizer now strips `system-reminder`, `local-command-caveat`, `command-message`,
  `command-name`, and `command-args` tags in addition to privacy tags
- Relative time formatting in MCP recall output
  - Progressive format: just now → Xm ago → Xh ago → Xd ago → YYYY-MM-DD

**Developer Tools**
- `--brief` flag for doctor command and health checks in skills
  - Quick pass/fail output for automated workflows

### Fixed
- Preserve SQLite PRAGMAs across connection reconnects
  - WAL mode and other pragmas now survive reconnection cycles
- Timestamp-only churn in publish output
  - Publish no longer regenerates files when only the timestamp changed

### Internal

**Code Quality Improvements**
- Extract duplicates and decompose long methods across codebase
- Extract ingester transaction body into focused methods
- Decompose `resolve_fact` into intention-revealing methods
- Extract `check_setup` and `detailed_stats` into focused helpers
- Fix N+1 query patterns in `recall.rb`
- Fix 6 quick wins from quality review (frozen strings, method sizes, naming)

**Research & Studies**
- QMD restudy (2026-02-02): adopt Claude Code plugin format, MCP structured content pattern,
  MCP query guide prompt, inline status checks
- claude-supermemory study: adopt SessionStart hook context injection, tool-specific observation
  compression, and relative time formatting

## [0.4.0] - 2026-02-02

### Added

**Semantic Search with FastEmbed**
- Integrated [fastembed-rb](https://github.com/khasinski/fastembed-rb) for high-quality local embeddings
  - Uses BAAI/bge-small-en-v1.5 model (384-dim, ~67MB ONNX, runs locally)
  - No API key required -- model downloaded once to `~/.cache/fastembed/`
  - Asymmetric query/passage encoding for better retrieval accuracy
- `FastembedAdapter` class implementing the existing `Generator` interface for drop-in replacement
- Benchmark retrieval scores jumped significantly with real embeddings:
  - Semantic easy: Recall@5 = 0.900, medium: 0.696
  - Hybrid aggregate: Recall@5 = 0.727 (was 0.266 with TF-IDF fallback)

### Documentation
- Updated benchmark results throughout README, spec/benchmarks/README, and architecture docs
- Replaced TF-IDF embedding references with FastEmbed in architecture documentation

## [0.3.0] - 2026-01-29

### Added

**Setup & Initialization**
- Version markers in CLAUDE.md files for upgrade detection
  - HTML comment format: `<!-- ClaudeMemory vX.Y.Z -->`
  - Enables version comparison and upgrade workflows
- `memory.check_setup` MCP tool for initialization detection
  - Returns status: healthy, needs_upgrade, partially_initialized, not_initialized
  - Checks databases, CLAUDE.md, version, and hooks configuration
  - Provides actionable recommendations
- `/setup-memory` skill for installation guidance
  - Comprehensive troubleshooting documentation
  - Step-by-step setup instructions
  - Links to diagnostic tools

**Database & Infrastructure**
- Schema version 6 with new tables:
  - `operation_progress` - Track long-running operation state (index generation, migrations)
  - `schema_health` - Record schema validation results and migration history
- WAL (Write-Ahead Logging) mode for better concurrency and crash recovery
- Incremental sync with `source_mtime` tracking to avoid re-processing unchanged files
- Atomic migrations with per-migration transactions for safety
- Configuration class for centralized ENV access and testability

**Search & Recall**
- `index` command to generate embeddings for semantic search
- Index command resumability with checkpoints (recover from interruption)
- Semantic search capabilities with embedding-based vector search
- Improved full-text search with empty query handling

**Session Intelligence**
- Session metadata extraction:
  - Git branch tracking (`git_branch`)
  - Working directory context (`cwd`)
  - Claude version tracking (`claude_version`)
  - Tool usage patterns (`tool_calls`)
- Session-aware fact extraction for better provenance

**Developer Tools**
- Enhanced `doctor` command with:
  - Schema validation and integrity checks
  - Migration history verification
  - Recovery suggestions for corrupted databases
- `stats` command for database statistics
- Recovery command for stuck long-running operations
- Transaction wrapper for ingestion atomicity

**Quality Improvements**
- Quality review workflow with Ruby expert perspectives:
  - `/review-for-quality` skill for comprehensive codebase review
  - Expert analysis from Sandi Metz, Jeremy Evans, Kent Beck, Avdi Grimm, Gary Bernhardt
  - Automated quality documentation generation
- Infrastructure abstractions (FileSystem, InMemoryFileSystem) for testability
- Domain model enhancements with immutable, self-validating objects

**Repository Analysis**
- `/study-repo` skill for deep analysis of external repositories
  - Systematic exploration through 6 phases (context, architecture, patterns, quality, comparison, adoption)
  - Generates comprehensive influence documents in `docs/influence/`
  - Updates `docs/improvements.md` with prioritized recommendations
  - Focus mode support for targeted analysis (testing, MCP, database, CLI, performance)
  - Integration with `/improve` workflow

**Error Handling**
- Graceful error messages when databases are missing or not accessible
- Structured error responses with recommendations
- Directs users to `memory.check_setup` for diagnosis

### Changed
- **IMPORTANT**: Switched from sqlite3 to extralite as required dependency
  - Extralite provides better concurrency and performance
  - Fixes database lock contention between MCP server and hooks
  - Extralite (~> 2.14) is now the only SQLite adapter
- Ingestion now tracks file modification time to skip unchanged content
- Migration process now uses per-migration transactions for atomicity
- Doctor command now includes schema validation and recovery guidance
- Index operations can resume from checkpoints after interruption
- MCP tool descriptions now emphasize memory-first workflow
- Tool descriptions are more directive ("Check FIRST", "Use BEFORE")
- Init command now adds version markers to generated CLAUDE.md files

### Fixed
- **Critical**: Database lock contention between MCP server and hooks
  - Switched to extralite adapter for better concurrent access
  - Improved busy timeout handling
- Database busy error handling for both SQLite adapters
- Concurrent access test for extralite adapter
- Public keyword placement in SQLiteStore (Ruby style conformance)
- Transaction safety for multi-step database operations

### Documentation
- Complete getting started guide (GETTING_STARTED.md)
- Enhanced plugin documentation with setup workflows
- Comprehensive examples for all features
- Architecture documentation updates
- Updated all documentation to reflect current codebase metrics
  - 20 commands (was documented as 16)
  - 18 MCP tools (was documented as 7-8)
  - 985 test examples (was documented as 583/426)
- Auto-initialization and upgrade design document (docs/auto_init_design.md)
- Multi-phase upgrade strategy documentation

### Internal
- Consolidated ENV access via Configuration class
- Registered new infrastructure modules in main loader
- Improved test coverage for new features
- Major code quality improvements with component extraction:
  - `Core::FactQueryBuilder` - Query construction logic from Recall
  - `Core::SetupStatusAnalyzer` - Setup status analysis from MCP Tools
  - `MCP::ToolDefinitions` - Tool definitions separated from server logic
  - `MCP::ResponseFormatter` - Response formatting with multiple query types
  - `Core::TextBuilder` - Text building utilities
  - `Core::ResultSorter` - Result sorting logic
  - `Core::EmbeddingCandidateBuilder` - Embedding candidate construction
  - `Core::FactCollector` - Fact collection logic
  - `Core::ResultBuilder` - Result building logic
- Init command test suite (19 examples)
- Setup detection test suite (25 examples)
- Error handling test suite (4 examples)
- Comprehensive test coverage (53 new tests)

## [0.2.0] - 2026-01-22

### Added

**Privacy & Security**
- Privacy tag system: `<private>`, `<no-memory>`, `<secret>` tags strip sensitive content from ingestion
- ContentSanitizer module with comprehensive sanitization logic
- ReDoS protection: Maximum 100 tags per ingestion to prevent regex attacks
- 100% test coverage for ContentSanitizer (security-critical module)

**Token Economics & Performance**
- Progressive disclosure pattern with two-phase queries:
  - `memory.recall_index` - Lightweight index with previews (~50 tokens per fact)
  - `memory.recall_details` - Full details on demand with provenance
- TokenEstimator module for accurate query result sizing
- 10x token reduction for initial memory searches
- N+1 query elimination in Recall class (reduced from 2N+1 to 3 queries via batch loading)
- IndexQuery object for cleaner full-text search logic
- QueryOptions parameter object for consistent option handling

**Semantic Shortcuts**
- `memory.decisions` - Quick access to architectural decisions and accepted proposals
- `memory.conventions` - Global coding conventions and style preferences
- `memory.architecture` - Framework choices and architectural patterns
- Shortcuts query builder with centralized predicate configuration
- Pre-configured queries eliminate manual search construction

**Claude Code Plugin**
- Full plugin structure for seamless Claude Code integration
- `.claude-plugin/plugin.json` manifest with marketplace metadata
- `hooks/hooks.json` with prompt hooks for Claude-powered extraction
- `skills/memory/SKILL.md` for `/memory` command

**Claude-Powered Fact Extraction**
- `memory.store_extraction` MCP tool for structured fact storage
- Accepts JSON with entities, facts, and decisions
- Prompt hooks trigger extraction on session stop
- No API key required - uses Claude Code's own session
- Full schema validation with truth maintenance

**Developer Experience**
- Exit code strategy for hooks with semantic constants:
  - `SUCCESS = 0` - Operation completed successfully
  - `WARNING = 1` - Completed with warnings (e.g., skipped ingestion)
  - `ERROR = 2` - Operation failed
- Comprehensive hook tests covering all event types (13 test cases)
- PrivacyTag value object for type-safe tag handling
- Empty query handling for FTS5 search

**Testing & Quality**
- 157 new test examples (grew from 426 to 583 total)
- 100% coverage for TokenEstimator (accuracy-critical)
- Comprehensive privacy tag tests including ReDoS protection
- Hook exit code verification tests

### Changed
- CLI hook commands now return standardized exit codes instead of mixed returns
- Recall queries optimized with batch loading for provenance and entities
- Index searches use QueryOptions for consistent parameter handling

### Documentation
- README restructured for clarity and quick onboarding
- New comprehensive examples documentation
- Simplified getting started experience

## [0.1.0] - 2026-01-20

### Added

- SQLite store with full MVP schema (entities, facts, provenance, conflicts)
- Transcript delta ingestion with cursor tracking
- Full-text search via SQLite FTS5
- NullDistiller for heuristic-based fact extraction
- Resolver for truth maintenance (supersession/conflict handling)
- Recall API with provenance receipts
- Sweep mechanics for time-bounded maintenance
- MCP server with memory tools
- Publish command for Claude Code memory integration
- CLI with all core commands
- Doctor command for health checks
- Hooks and output style templates
