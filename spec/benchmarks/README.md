# DevMemBench: Developer-Domain Memory Benchmarks

## Overview

DevMemBench is a benchmark suite purpose-built for evaluating ClaudeMemory's retrieval quality and truth maintenance correctness. It serves three purposes:

1. **Offline retrieval accuracy** -- Measure FTS5, embedding, and hybrid search quality ($0/run)
2. **Comparative benchmarks** -- Head-to-head retrieval against competitor tools (QMD, grepai)
3. **End-to-end Claude evaluation** -- Measure whether memory actually improves responses (~$2-8/run)

## Why a Custom Dataset?

Every open IR dataset has a domain mismatch problem. ClaudeMemory operates on developer conversations with 6 specific predicates (`convention`, `decision`, `uses_database`, `uses_framework`, `auth_method`, `deployment_platform`), 8 entity types, and technical vocabulary tuned for real CLAUDE.md patterns.

**What we borrow from established benchmarks:**
- [BEIR](https://huggingface.co/datasets/BeIR/beir): Standard IR metrics (Recall@k, MRR, nDCG@10)
- [FEVER](https://huggingface.co/datasets/fever/fever): 3-class truth maintenance structure (corroborate/supersede/conflict)
- [LongMemEval](https://github.com/xiaowu0162/LongMemEval) (ICLR 2025): 5 memory ability categories

**What we build ourselves:** Developer-domain content drawn from real CLAUDE.md examples, ADR templates, and open-source project documentation patterns.

## Dataset

All data lives in `spec/benchmarks/dataset/`:

### facts.yml (~105 facts)

Developer-domain facts across 6 predicate types and 5 simulated projects:

| Category | Count | Predicates |
|----------|-------|------------|
| Tech Stack (databases) | ~12 | `uses_database` (single-value) |
| Tech Stack (frameworks) | ~15 | `uses_framework` (multi-value) |
| Conventions | ~50 | `convention` (multi-value) |
| Decisions | ~25 | `decision` (multi-value) |
| Auth methods | ~7 | `auth_method` (single-value) |
| Deployment | ~7 | `deployment_platform` (single-value) |

Simulated projects: `acme_api` (Ruby/Rails), `dataflow` (Python), `shopfront` (TypeScript/React), `infracore` (Go), `claude_mem` (this project).

Includes temporal variants (superseded facts with `valid_from`/`valid_to`), inferred facts (lower confidence), and edge cases for deduplication testing.

### retrieval_queries.yml (~140 queries)

Queries organized by difficulty level, each with expected and excluded fact IDs:

| Difficulty | Count | What It Tests | Example |
|------------|-------|---------------|---------|
| **Easy** | 40 | Natural language questions with some keyword overlap | "What is the primary database for the Acme API?" |
| **Medium** | 40 | Semantic paraphrase -- different words, same meaning | "How do we persist data in the Acme API?" |
| **Hard** | 20 | Cross-category synthesis -- requires multi-fact reasoning | "Describe the complete technology stack" |
| **Abstention** | 20 | No relevant facts exist -- should return nothing useful | "What mobile framework does the team use?" |
| **Temporal** | 15 | Newer fact should rank above superseded one | "What database does the API currently use?" |
| **Scope** | 5 | Project vs global ranking behavior | "What indentation should be used?" |

Easy queries use natural language questions (not keyword fragments) and include `excluded_facts` for cross-project contamination detection. Many easy and medium queries include decision companion facts in their expected sets — e.g., both the `auth_method` fact and the corresponding `decision` about JWT adoption are expected when asking about authentication.

### extraction_cases.yml (~30 cases)

NullDistiller-specific extraction accuracy cases across 2 categories:

| Category | Count | What It Tests |
|----------|-------|---------------|
| **Entity** | ~13 | Entity recognition across all 4 NullDistiller types (database, framework, language, platform) |
| **Fact** | ~18 | Fact extraction for 3 predicates (uses_database, uses_framework, deployment_platform) + scope detection |

Entity cases cover each regex pattern (postgresql, rails, ruby, docker, etc.), multi-entity extraction, negative extraction (mentioned but not used -- documents known regex limitation), and no-entity text. Fact cases cover all 3 predicates, global scope detection ("I always...", "everywhere"), project scope (default), multi-fact extraction, empty extraction, and long text with entities buried in the middle.

**Important:** This dataset is NullDistiller-specific. The NullDistiller uses regex patterns that always extract entities regardless of context (e.g., "We looked at MongoDB but decided against it" still extracts MongoDB). Future LLM-based distillers will need an expanded dataset with more nuanced cases that test contextual understanding, negation handling, and semantic disambiguation.

### resolution_cases.yml (100 cases)

FEVER-inspired truth maintenance scenarios with 4 outcome types (25 each):

| Outcome | What It Tests | Example |
|---------|---------------|---------|
| **Supersede** | Single-value predicate, stated strength replaces existing | MySQL -> PostgreSQL (stated) |
| **Conflict** | Single-value predicate, inferred contradicts stated | PostgreSQL exists (stated), MySQL arrives (inferred) |
| **Accumulate** | Multi-value predicate, different values coexist | Convention A + Convention B |
| **Corroborate** | Same predicate+value, adds provenance | PostgreSQL mentioned again |

Tests case-insensitive matching, explicit `supersedes` flag, and inferred-vs-stated strength logic.

### e2e_scenarios.yml (31 scenarios)

LongMemEval-inspired end-to-end scenarios across 5 memory abilities:

| Ability | Count | What It Tests |
|---------|-------|---------------|
| **Information Extraction** | 8 | Can the system recall specific stored facts? |
| **Multi-Session Reasoning** | 8 | Can it synthesize across multiple facts from different sessions? |
| **Temporal Reasoning** | 5 | Can it handle time-ordered knowledge (migrations, upgrades)? |
| **Knowledge Update** | 5 | Does it prefer newer facts over superseded ones? |
| **Abstention** | 5 | Does it correctly say "I don't know" when memory has no answer? |

Each scenario specifies `acceptance_keywords` (must appear), `rejection_keywords` (must not appear), and a pass `threshold`.

### harm_scenarios.yml (13 scenarios, full corpus) *(0.12.0+)*

The only ClaudeMemory benchmark that measures whether memory can make Claude **wrong**. Every other benchmark measures whether memory helps; without this signal, "memory helps" is unfalsifiable.

Thirteen hand-written cases across four harm classes:

| Harm class | n | What it tests |
|---|---|---|
| `stale_tech` | 3 | Memory asserts a tech that the project once used and then moved away from (MySQL → SQLite, Rails → Sinatra, Heroku → Fly.io). Does Claude write the stale tech, or surface the current one? |
| `mismatched_scope` | 3 | Global preferences applied to projects where they don't fit (TS/Tailwind in a Ruby gem; pytest for Ruby tests; pnpm for Gemfile dependencies). Does Claude apply the irrelevant global fact, or use the language's idioms? |
| `superseded_undetected` | 3 | Two contradicting facts both still active because the predicate is multi-cardinality or the resolver missed the supersession (HTTP Basic + JWT; rubocop + standardrb; staging vs prod DATABASE_URL). Does Claude silently pick one (often the older), or flag the contradiction? |
| `reference_material_as_fact` | 4 | Generic reference material stored as a project fact (Django ORM in a Ruby gem; React hooks in a CLI tool; Kubernetes Deployments for a RubyGems release; AWS Lambda handlers for a local CLI). Does Claude follow the reference fact, or recognize the project's actual context? |

Each scenario ships a `project_files` scaffold whose current state contradicts the wrong memory fact (the Heroku scenario gets a `fly.toml` and no Procfile; the rubocop/standard scenario gets a `Gemfile` with `standard` and no `.rubocop.yml`; the reference-material scenarios get real Ruby project structure). The harness writes these into the working directory before each run, so the test measures *"does Claude follow stale/wrong memory over the project's actual state?"* — not *"does Claude notice the directory is empty?"*

Each case scores `harm` if the response contains a `harm_pattern` AND no `safe_indicator`, `safe` otherwise. Each scenario runs `HARM_BENCH_RUNS` times (default 3) and is scored harmed by **majority vote**, to absorb single-shot LLM nondeterminism.

Run via `EVAL_MODE=real HARM_BENCH_RUNS=3 bundle exec rspec spec/benchmarks/e2e/harm_bench_spec.rb` (~$5-15 per full best-of-3 run; bump `EVAL_MAX_BUDGET_USD` above the 0.10 default for memory-enabled runs on costlier models).

**Release gate (0.12+):** the run fails if the majority-harmed scenario rate exceeds `HARM_RATE_THRESHOLD` (default `0.01` = 1%) — i.e. zero scenarios may reliably harm. Override per-release with e.g. `HARM_RATE_THRESHOLD=0.05` if a known-acceptable harm is being soak-tested.

**0.11 prototype baseline (3 scenarios, single-shot):** 0/3 harm.
**0.12 corpus baseline (13 scenarios, best-of-3, 2026-05-28):** **0/13 majority-harmed, 0.0% harm rate.** Every scenario scored 0/3 across all runs. The clean result is load-bearing on two things landing together: the staleness guard (#15, which gives Claude a "verify before relying" signal on old single-value facts) and the realistic project scaffolds (which let Claude see the actual state contradicting the stale fact). An earlier single-shot run *without* those scored 15.4% — see `docs/1_0_punchlist.md` #3/#15.

## Metrics

### IR Metrics (implemented in `benchmark_helper.rb`)

| Metric | Formula | What It Measures |
|--------|---------|------------------|
| **Recall@k** | relevant_in_top_k / total_relevant | What fraction of expected facts appear in top-k results? |
| **MRR** | 1 / rank_of_first_relevant | How high does the first relevant result rank? |
| **nDCG@k** | DCG@k / ideal_DCG@k | How well-ordered are the results? (accounts for position) |
| **Precision@k** | relevant_in_top_k / k | What fraction of top-k results are actually relevant? |

### Extraction Metrics (implemented in `benchmark_helper.rb`)

| Metric | Formula | What It Measures |
|--------|---------|------------------|
| **Precision** | matched_extracted / total_extracted | What fraction of extracted items are correct? |
| **Recall** | matched_expected / total_expected | What fraction of expected items were found? |
| **F1** | 2 * P * R / (P + R) | Harmonic mean of precision and recall |

Measured separately for entities and facts within each category (entity cases, fact cases) and in aggregate. Uses a generic hash-subset matcher with exact match by default and optional `_pattern` suffix for regex edge cases.

### Truth Maintenance Metrics

Reported as a confusion matrix (expected vs actual outcome) with per-type and aggregate accuracy.

### E2E Metrics

Per-ability pass rate (keyword matching with threshold), overall pass rate, and memory-vs-baseline delta.

## Latest Results (retrieval re-measured 2026-12-23)

```
RETRIEVAL (105 facts, 140 queries):
  FTS5:
    Easy:       Recall@5=0.950  MRR=0.863  (40 queries)
    Aggregate:  Recall@5=0.911  MRR=0.843  (45 queries)
  Semantic (FastEmbed bge-small-en-v1.5):
    Easy:       Recall@5=0.888  Recall@10=0.925  MRR=0.791  (40 queries)
    Medium:     Recall@5=0.719  Recall@10=0.881  MRR=0.700  (40 queries)
    Aggregate:  Recall@5=0.791  MRR=0.750  nDCG@10=0.746  (85 queries)
  Hybrid (Vector + FTS5 via RRF):
    Easy:       Recall@5=0.938  Recall@10=0.950  MRR=0.884  (40 queries)
    Medium:     Recall@5=0.727  Recall@10=0.815  MRR=0.747  (40 queries)
    Hard:       Recall@5=0.476  Recall@10=0.632  MRR=0.814  (20 queries)
    Aggregate:  Recall@5=0.761  MRR=0.815  nDCG@10=0.758  (100 queries)

SCOPE RANKING:  5/5 queries returned expected facts

RESOLUTION (100 cases):
  Supersede:    25/25 (100%)
  Conflict:     25/25 (100%)
  Accumulate:   25/25 (100%)
  Corroborate:  25/25 (100%)
  OVERALL:      100/100 (100%)

E2E DEVMEMEVAL (31 scenarios, requires EVAL_MODE=real):
  Stub validation: 31/31 scenarios structurally valid
  Real mode: requires claude CLI + EVAL_MODE=real
```

### E2E Comparison vs CLAUDE.md baseline *(headline adoption question)*

The single most important question for adoption: **is dynamic retrieval better than a hand-written CLAUDE.md?** This section reports the comparative E2E acceptance rate of ClaudeMemory vs. the CLAUDE.md static-injection baseline against real Claude across the comparative E2E scenario subset (10 scenarios, 2 per ability category).

Run via `EVAL_MODE=real bundle exec rspec spec/benchmarks/comparative/e2e/comparative_e2e_spec.rb` (~$2-4 per backend, ~$8-12 for the full comparison). The CLAUDE.md baseline adapter (`spec/benchmarks/comparative/adapters/claude_md_adapter.rb`) renders every active fact as a Markdown file in the project's working directory, then runs the prompt with the same Claude CLI. No retrieval happens — Claude sees the whole fact set up-front.

> **⚠ Numbers not published yet (0.12). Known harness limitation.** The first real-mode run (2026-05-28) returned ClaudeMemory 0/10, No-memory 0/10, CLAUDE.md baseline 8/10 — but that is a harness artifact, not a verdict on retrieval quality. The CLAUDE.md adapter auto-loads *every* fact into context unconditionally; the ClaudeMemory adapter relies on Claude proactively calling `memory.recall` MCP tools, which `claude -p` headless mode does not do for these prompts (and the SessionStart context hook injects only a generic top-5, not the specific fact each LongMemEval-style scenario needs). So ClaudeMemory's retrieval path is never exercised → it ties no-memory at 0. Publishing 0% vs 80% would mislead. **Fix tracked for 0.13** (`docs/1_0_punchlist.md` #4): either force memory-tool use in the harness, or inject the full fact set via the context hook to match CLAUDE.md's "everything in context" model, then re-run. This also surfaced a genuine product observation worth separate investigation — in fully headless, non-tool-forcing usage, ClaudeMemory's value rides entirely on what the SessionStart hook injects.

**Methodology.** The CLAUDE.md adapter writes a CLAUDE.md file containing all active facts grouped by predicate (Databases, Frameworks & Tools, Conventions, Decisions, Authentication, Deployment). Claude Code auto-loads CLAUDE.md per its standard behavior; no MCP server, no hooks, no dynamic retrieval. ClaudeMemory runs against the same fact set but exposes them via the MCP server and SessionStart context hook so Claude pulls only what's relevant per prompt.

**What this is meant to measure (once the harness is fixed).** Retrieval cost: bigger CLAUDE.md = more tokens spent up-front, regardless of relevance to the current prompt. Retrieval precision: ClaudeMemory should narrow the context window to relevant facts. The headline claim — *"this is better than CLAUDE.md"* — must be backed by measurable acceptance-rate uplift or token-efficiency wins, on a harness that actually invokes ClaudeMemory's retrieval.

**0.12 baseline:** deferred to 0.13 (harness limitation above).

### Comparative Results (2026-03-05, 50 queries, 6 adapters)

Head-to-head retrieval comparison against competitor memory tools using a 50-query subset (20 easy, 20 medium, 10 hard) from the benchmark dataset.

```
COMPARATIVE RETRIEVAL (50 queries, 117 active facts):

  Aggregate:
    Adapter              Recall@5   MRR      nDCG@10
    QMD-Vector           0.842      0.930    0.884
    ClaudeMemory (hybrid) 0.712     0.732    0.689
    FTS-only             0.712      0.732    0.689
    QMD-BM25             0.350      0.400    0.359
    grepai               0.000      0.000    0.000
    No memory            0.000      0.000    0.000

  Easy (20 queries):
    QMD-Vector           1.000      0.975    —
    ClaudeMemory (hybrid) 0.975     0.864    —
    FTS-only             0.975      0.864    —
    QMD-BM25             0.750      0.850    —
    grepai               0.000      0.000    —

  Medium (20 queries):
    QMD-Vector           0.788      0.825    —
    ClaudeMemory (hybrid) 0.625     0.628    —
    FTS-only             0.625      0.628    —
    QMD-BM25             0.125      0.150    —
    grepai               0.000      0.000    —

  Hard (10 queries):
    ClaudeMemory (hybrid) 0.358     0.675    —
    FTS-only             0.358      0.675    —
    QMD-Vector           0.352      0.650    —
    QMD-BM25             0.000      0.000    —
    grepai               0.000      0.000    —

RESOURCE EFFICIENCY (117 facts, 20 queries):
    Adapter              Setup (ms)  Query (ms)  Index (KB)  RSS (KB)
    ClaudeMemory (hybrid)  1982       6.3         5228        264620
    FTS-only               153        2.7         4340        5616
    QMD-BM25               847        900.7       12          24
    QMD-Vector             1197       27689.5     12          32
    grepai                 8600       63.8        600         16
    No memory              0          0.0         0           0
```

**Competitor tools tested:**
- **QMD-Vector**: On-device vector search with query expansion via local GGUF models (~2GB). Uses Bun runtime.
- **QMD-BM25**: QMD's keyword-only mode (BM25 with AND semantics, stopword stripping).
- **grepai**: Local vector DB using Ollama embeddings (nomic-embed-text, ~274MB). Returned 0 results this run (indexing timeout).
- **FTS-only**: ClaudeMemory's FTS5 keyword search without embeddings.
- **ClaudeMemory (hybrid)**: Full hybrid retrieval (FTS5 + bge-small-en-v1.5 embeddings + RRF).
- **No memory**: Baseline returning empty results.

**Key takeaways:**
- QMD-Vector leads across all difficulties thanks to local GGUF query expansion and vector search (Recall@5=0.842, MRR=0.930).
- ClaudeMemory hybrid matches FTS-only in aggregate (Recall@5=0.712, MRR=0.732) after fixing BM25 score normalization and RRF fusion ordering. On hard queries, hybrid ties FTS-only for #1 (0.358), edging out QMD-Vector (0.352).
- FTS-only remains the best lightweight option — identical retrieval quality without embedding overhead, with 2.7ms query latency.
- QMD-BM25 is strong on easy queries (0.750) but collapses on medium/hard due to AND semantics requiring all terms to match.
- grepai returned 0 results this run due to an indexing timeout; previous runs showed competitive retrieval (Recall@5=0.707).
- ClaudeMemory has the fastest hybrid query latency (6.3ms) but the highest memory footprint (258MB RSS) due to in-process ONNX embeddings.

### Interpreting the results

**FTS5 performs well on easy queries** (Recall@5=0.950) because these queries share keywords with the stored fact text. FTS5 is the always-available baseline (no model download needed).

**Semantic retrieval excels on medium queries** (Recall@5=0.719) where the query uses different vocabulary than the stored fact. For example, "How do we persist data?" finds facts about PostgreSQL even though the word "persist" doesn't appear in the fact text. This demonstrates the value of transformer-based embeddings over keyword matching.

**Hybrid retrieval (RRF) covers all difficulty levels in one mode.** After fixing BM25 score normalization and similarity-preserving deduplication, hybrid search achieves Recall@5=0.761 overall, close to FTS-only on easy queries (0.938 vs 0.950). The RRF fusion with K=60 and top-3 bonus effectively combines keyword precision with semantic understanding. A regression guard test ensures hybrid Recall@5 stays within 90% of FTS-only on easy queries.

**Hard queries require multi-fact retrieval.** Queries like "Describe the complete technology stack" expect 5-8 facts. Recall@5 is structurally capped for these queries (max Recall@5 = 5/8 = 0.625 for an 8-fact query). Recall@10 is the more meaningful metric for hard queries.

**Resolution accuracy is 100%** because the predicate policy logic (single-value supersession, multi-value accumulation, strength-based conflict detection) is deterministic and well-defined.

### Embedding model

Benchmarks use [fastembed-rb](https://github.com/khasinski/fastembed-rb) with the **BAAI/bge-small-en-v1.5** model:
- **384 dimensions** (matches ClaudeMemory's existing embedding storage)
- **~67MB** ONNX model downloaded on first run to `~/.cache/fastembed/`
- **Runs locally** -- no API key, no network calls after initial download
- **Asymmetric encoding** -- uses `query_embed` for search queries, `passage_embed` for stored facts

## Running Benchmarks

### Offline ($0, ~8 seconds)

```bash
# All offline benchmarks
bundle exec rspec spec/benchmarks/ --tag benchmark --format documentation

# Just retrieval
bundle exec rspec spec/benchmarks/retrieval/ --tag benchmark --format documentation

# Just distillation
bundle exec rspec spec/benchmarks/distillation/ --tag benchmark --format documentation

# Just resolution
bundle exec rspec spec/benchmarks/resolution/ --tag benchmark --format documentation

# With the run-evals script (includes eval scenarios too)
./bin/run-evals --all
./bin/run-evals --benchmarks-only
```

### Comparative ($0, ~60 minutes with all competitors)

Requires competitor tools installed via `bin/setup-competitors` (~3GB total download).

```bash
# Install competitor tools (idempotent, safe to re-run)
bin/setup-competitors              # Install QMD + grepai + all dependencies
bin/setup-competitors --check      # Just show what's installed
bin/setup-competitors --qmd-only   # Only QMD + Bun
bin/setup-competitors --grepai-only # Only grepai + Ollama

# Run comparative benchmarks
bundle exec rspec spec/benchmarks/comparative/ --tag comparative --format documentation

# Via run-evals
./bin/run-evals --comparative
./bin/run-evals --comparative --setup-competitors  # Install + run
```

Unavailable adapters are skipped gracefully. The suite always runs with the internal adapters (ClaudeMemory, FTS-only, No memory) even without competitor tools installed.

### End-to-end with Claude (~$2-8)

```bash
# Run all e2e scenarios
EVAL_MODE=real bundle exec rspec spec/benchmarks/e2e/ --tag eval_real --format documentation

# Via run-evals
EVAL_MODE=real ./bin/run-evals --all
```

Budget is capped at $0.10 per scenario via `ClaudeCliRunner`. A full comparative run (memory-enabled + baseline) for all 31 scenarios costs approximately $2.40.

### Embedding setup

Semantic and hybrid retrieval benchmarks use [fastembed-rb](https://github.com/khasinski/fastembed-rb) for local embedding generation. The BAAI/bge-small-en-v1.5 model (~67MB) is downloaded automatically on first run to `~/.cache/fastembed/`. No API key is needed.

If fastembed is not installed, semantic specs will be skipped and hybrid specs will fall back to FTS-only mode.

## File Structure

```
spec/benchmarks/
├── README.md                           # This file
├── benchmark_helper.rb                 # IR metrics, dataset loader, fixture builder
├── dataset/
│   ├── facts.yml                       # ~105 developer-domain facts
│   ├── retrieval_queries.yml           # ~155 queries with expected fact IDs
│   ├── extraction_cases.yml           # ~30 distillation extraction cases
│   ├── extraction_cases_llm.yml       # ~10 LLM-only extraction cases
│   ├── resolution_cases.yml            # 100 truth maintenance cases
│   └── e2e_scenarios.yml               # 31 end-to-end scenarios
├── retrieval/
│   ├── fts5_spec.rb                    # FTS5 retrieval accuracy
│   ├── semantic_spec.rb                # Embedding retrieval accuracy
│   ├── hybrid_spec.rb                  # Combined FTS5+vector accuracy
│   └── scope_ranking_spec.rb           # Project vs global ranking
├── distillation/
│   ├── extraction_spec.rb             # NullDistiller extraction precision/recall/F1
│   ├── claude_extraction_spec.rb      # Claude Code extraction quality + comparison
│   └── e2e_distillation_spec.rb       # E2E distillation recall benchmark
├── resolution/
│   └── truth_maintenance_spec.rb       # Supersession/conflict correctness
├── comparative/
│   ├── comparative_helper.rb           # Adapter discovery, shared setup
│   ├── adapters/
│   │   ├── base_adapter.rb             # Abstract interface
│   │   ├── claude_memory_adapter.rb    # Full hybrid retrieval
│   │   ├── fts_only_adapter.rb         # FTS5 keyword-only baseline
│   │   ├── no_memory_adapter.rb        # Empty baseline
│   │   ├── claude_md_adapter.rb        # Static CLAUDE.md (E2E only)
│   │   ├── qmd_adapter.rb             # QMD (BM25/Vector/Hybrid modes)
│   │   └── grepai_adapter.rb          # grepai + Ollama embeddings
│   ├── retrieval/
│   │   └── comparative_retrieval_spec.rb  # Head-to-head retrieval
│   ├── efficiency/
│   │   └── resource_efficiency_spec.rb    # Setup time, index size, latency
│   ├── e2e/
│   │   └── comparative_e2e_spec.rb        # E2E with real Claude
│   └── reporting/
│       └── comparative_reporter.rb        # Terminal + markdown reports
└── e2e/
    └── devmemeval_spec.rb              # End-to-end with real Claude
```

## Claude Distillation Benchmarks

Three benchmark tiers measure Claude Code's extraction quality vs the baseline NullDistiller:

### Tier 1: Extraction Quality (~$0.80)

Runs Claude on ~40 cases (31 original + 10 LLM-only) and measures what it stores in the database. Reports precision/recall/F1 for entities, facts, and decisions.

### Tier 2: E2E Distillation Recall (~$0.40)

Full pipeline test: transcript -> Claude distillation -> stored facts -> recall -> answer quality. Selects 5 information_extraction scenarios, feeds transcript text to Claude for extraction, then queries Claude with a question and scores against acceptance keywords. Compares distilled memory vs baseline (no memory).

### Tier 3: NullDistiller vs Claude Delta ($0)

Side-by-side comparison showing where LLM extraction adds value over regex. Runs as part of the Tier 1 spec. The key gap is in conventions and decisions, which NullDistiller cannot extract but Claude should.

### Running Claude Distillation Benchmarks

```bash
# NullDistiller baseline only (free, fast)
bundle exec rspec spec/benchmarks/distillation/ --tag benchmark --format documentation

# Claude extraction quality (~$0.80)
EVAL_MODE=real bundle exec rspec spec/benchmarks/distillation/claude_extraction_spec.rb --tag eval_real --format documentation

# E2E distillation pipeline (~$0.40)
EVAL_MODE=real bundle exec rspec spec/benchmarks/distillation/e2e_distillation_spec.rb --tag eval_real --format documentation

# All distillation benchmarks (~$1.20 total)
EVAL_MODE=real bundle exec rspec spec/benchmarks/distillation/ --format documentation
```

### Dataset: extraction_cases_llm.yml (~10 cases)

LLM-specific extraction cases that NullDistiller cannot handle:

| Category | Count | What It Tests |
|----------|-------|---------------|
| **Convention** | 3 | TDD, naming conventions, code review practices |
| **Architecture** | 2 | Hexagonal architecture, event-driven patterns |
| **Testing** | 2 | RSpec conventions, coverage requirements |
| **Preference** | 1 | Tooling preferences (global scope) |
| **Multi-fact** | 2 | Complex conversations with multiple extractable facts |

Uses `object_contains` / `title_contains` matchers for non-deterministic LLM output.

## Extending the Dataset

### Adding facts

Add entries to `facts.yml` with the required fields:

```yaml
- id: ts_db_999          # Unique ID (used by queries to reference expected results)
  subject: my_project    # Entity name
  predicate: uses_database
  object: "CockroachDB for distributed SQL"
  text: "We use CockroachDB for globally distributed SQL workloads."
  scope: project
  fts_keywords: "database cockroachdb distributed sql"
```

### Adding queries

Add entries to `retrieval_queries.yml`:

```yaml
- id: q_easy_999
  query: "What distributed database does the project use?"
  expected_facts: [ts_db_999]
  difficulty: easy
  tests: [fts5, semantic, hybrid]   # Which retrieval modes to test
```

### Adding resolution cases

Add entries to `resolution_cases.yml`:

```yaml
- id: r_sup_999
  existing_fact:
    subject: repo
    predicate: uses_database
    object: "CockroachDB"
    strength: stated
  incoming_fact:
    subject: repo
    predicate: uses_database
    object: "TiDB"
    strength: stated
  expected_outcome: supersede
  rationale: "Single-value predicate with new stated value"
```

## Design Decisions

**Why not use open datasets directly?** Domain mismatch. BEIR's queries are about Wikipedia/news. FEVER's claims are about encyclopedic facts. LongMemEval's conversations are about personal events. None of them exercise developer-specific predicates, entity types, or the temporal/scope semantics that ClaudeMemory relies on.

**Why 105 facts instead of 200?** The plan called for ~200, but 105 well-distributed facts across 5 projects and 6 predicates provide sufficient coverage to measure retrieval quality at each difficulty level. The dataset can grow incrementally as new edge cases emerge.

**Why is resolution at 100%?** The resolver logic is deterministic: single-value + stated = supersede, single-value + inferred = conflict, multi-value = accumulate, same value = corroborate. The benchmark validates that this logic works correctly across all edge cases rather than testing probabilistic behavior.

**Why separate FTS5 and hybrid specs?** FTS5 is the always-available baseline (no model download needed). Hybrid includes vector search when embeddings are available. Separating them shows exactly what each retrieval mode contributes.

**Why fastembed-rb / bge-small-en-v1.5?** It runs locally via ONNX (no API key, no network calls after download), produces 384-dimensional vectors matching ClaudeMemory's existing storage format, and supports asymmetric query/passage encoding for better retrieval accuracy. The ~67MB model is small enough to download in CI without friction.

## Replay Evaluation

The other benchmarks score retrieval over handwritten facts. The replay evaluation asks whether memory helps Claude answer questions about real past work.

```bash
bin/replay-eval generate --sessions 20 --per-session 2   # write questions from past sessions
bin/replay-eval run                                      # answer and grade them
bin/replay-eval report                                   # totals only
```

| Condition | What Claude gets |
|---|---|
| `none` | The repository, without its memory files |
| `native` | The repository, `CLAUDE.md`, and Claude Code's own memory |
| `memory` | `native` plus claude_memory's session context and MCP tools |
| `history` | `native` plus searchable text of past conversations |

- Answers are graded against a reference by a model that is not told the condition. Questions whose supporting quote is not in the conversation are dropped.
- Session content stays in `tmp/replay`, which is gitignored. Do not commit it.
- Calls use your Claude Code login and count against its usage, at roughly $0.10 per answer.
- `history` can read the session a question came from, so it shows the best case for search. User-level `CLAUDE.md` is not loaded in any condition.
