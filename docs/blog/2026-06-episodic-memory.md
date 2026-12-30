# Your Claude Code memory now remembers *what happened* — not just *what's true*

*Draft announcement for ClaudeMemory. Picks up from the v0.6.0 post (March 2026) and covers the arc through v0.13.2: search that grew up, a dashboard, trust signals, and a new episodic observation layer.*

---

The last time I posted here was **v0.6.0**, back in March — sqlite-vec vector search, SessionStart context injection, the compact/export commands, and the first DevMemBench numbers. That was nearly four months and **a dozen releases** ago. [ClaudeMemory](https://github.com/codenamev/claude_memory) — long-term, self-managed memory for Claude Code — has grown up a lot since. Three things are worth your attention: **search got much smarter**, there's now a **local dashboard**, and the headline of the 0.13 line is an **episodic observation layer**. Here's the tour, newest idea last.

It's still the same deal underneath: pure Ruby + SQLite, runs entirely on your machine, **no API keys, no cloud, no configuration.** It just learns as you work.

## 1. Search grew up: keyword → hybrid, with local embeddings

v0.6.0 shipped raw sqlite-vec vector search. Since then retrieval has matured into something you'd actually trust to find the right fact:

- **Hybrid by default** — FTS5 keyword search and vector similarity are fused with Reciprocal Rank Fusion, so exact terms *and* paraphrases both land. Ask "how does the app handle user sessions" and it finds the JWT/auth facts even though you never said "JWT."
- **Local embeddings, still no API key** — a pluggable provider system (v0.12.x) runs [fastembed-rb](https://github.com/khasinski/fastembed-rb) (BAAI/bge-small-en-v1.5, 384-dim) entirely on your machine.
- **Optional, opt-in** — the default install stays light on plain FTS5; turn on vectors when you want them with `claude-memory setup-vectors`, and the doctor tells you which provider is active.

How well does it work now? On a 155-query developer-domain benchmark: FTS5 keyword recall@5 of **97.5%** on exact matches, semantic recall@5 of **78.6%** on paraphrased queries, hybrid **72.7%** across the full mix — and truth-maintenance correctness of **100%** across 100 supersession/conflict cases. In A/B evals, memory-enabled answers beat the no-memory baseline **100%** of the time on the recall scenarios.

## 2. A dashboard, so you can actually *trust* your memory

A memory you can't inspect is a memory you can't trust. `claude-memory dashboard` opens a local web UI (nothing leaves your machine) that turns the SQLite files into something you can read:

- **Trust panel** — token budget per session (p50/p95), a quality score that flags facts asserted without a reason, utilization, and 👍/👎 feedback.
- **Moments feed** — a live stream of what memory did: ingested, recalled, swept.
- **Conflicts** — contradictions clustered with a one-click bulk-reject, so a stray "we use MySQL" from a comparison doesn't quietly poison your `uses_database` fact.
- **Knowledge / Reuse / Health / Timeline** — what memory knows, what it actually reuses, whether the hooks and vector index are wired correctly.

The same signals are available headless: `claude-memory digest` writes a weekly Markdown report, and `claude-memory show` prints exactly what memory *would* inject at your next session start.

### Also shipped since v0.6.0

The connective tissue that makes the above trustworthy:

- **Trust & cost signals (v0.11)** — per-session token budget, a hallucination-rate quality score, and a first-week ROI nudge that prints `memory contributed N facts this session` so you see the value without hunting for it.
- **Predicate-vocabulary correctness (v0.9)** — facts like `uses_framework` became multi-value (real projects use Rails *and* Turbo *and* Tailwind), with `reject`/`restore` to fix mistakes instead of living with them.
- **Release discipline & self-audit (v0.12)** — a documented public API surface, a pre-release smoke gate, a benchmark scoreboard that fails the release on a regression, `claude-memory audit` for memory health, and optional OpenTelemetry ingestion for per-call cost.
- **Robustness from a real bug report (v0.13.2)** — one issue surfaced three independent failure modes, now closed: adopting a non-384-dim embedding model rebuilds the vector table instead of hard-failing, a corrupt FTS5 rank index is detected by the doctor and self-heals during the sweep, and `serve-mcp` can no longer orphan after a hard client kill. Same release trimmed the published gem from ~28MB to 606K by dropping the repo's own dogfooding DB from the manifest.

## 3. The new idea: episodic memory (v0.13.0)

Here's the leap. Until now, ClaudeMemory stored **facts** — durable truths like `uses_database: sqlite`. Facts answer *"what is true."* But a session is also full of *"what happened"*: decisions made, preferences expressed in passing, paths tried and abandoned. That's **episodic** memory, and it's a different shape.

v0.13.0 adds an append-only **observation log** alongside the fact store, modeled on [Mastra's Observational Memory](https://mastra.ai/research/observational-memory).

| | Facts (semantic) | Observations (episodic) |
|---|---|---|
| Capture | Durable truths — `uses_database: sqlite` | Narrative — "decided to gate promotion on corroboration" |
| Changes | Explicitly (supersession, rejection) | Automatically (dedup, consolidation, expiry) |
| Promotion | — | Promoted to a fact only after corroboration (≥2 sightings) |

**Why this is more than a second table — it's an anti-hallucination gate built into the memory model.** The old distiller committed a fact the *first* time it saw a claim. So a database named once in a comparison could harden into a false `uses_database` — a failure I hit again while building this very release. Observations flip the default: a claim becomes an observation immediately, but only graduates to a *fact* once it **recurs**. Require a second sighting, and one-off noise never becomes false memory.

It runs at **zero extra API cost**, the same way the rest of memory does — by riding the Claude Code session you're already in:

- **Observer** — a regex pass plus Claude-as-observer (in the SessionStart context hook) emit observations as you work.
- **Reflector** — deterministic dedup and TTL-expiry run shell-side on `PreCompact`/`SessionEnd`; richer semantic consolidation rides the *next* turn's context injection. Superseded observations are **tombstoned, never deleted** — provenance is preserved, unlike a lossy compression.
- **Promotion bridge** — corroborated observations cross the gate into facts.

You can see and steer all of it: a first-class **Observations** panel in the dashboard (counts, promotion readiness, compression), the `claude-memory observations` command, three new MCP tools, and a `/reflect` skill for a guided survey → consolidate → promote pass.

### What's the evidence?

Straight answer: the observational layer is **young, and I've been measuring it on my own usage rather than guessing.** The most honest data point so far is what happened *after* 0.13.0 shipped.

In **0.13.1** I audited every observation in a real dogfooding project DB — and found the layer was barely working. It was producing **~no useful observations while quietly injecting noise** into sessions: 38 of 117 obvious-noise rows (spec fixtures, CHANGELOG rows, benchmark output, the distiller's own source comments) slipped past the filter; dedup matched only exact strings, so corroboration never accumulated and the promotion gate could never fire; and the LLM-authored capture path had been called *zero* times in the layer's lifetime. Three measured defects, all fixed in 0.13.1 — a high-precision Layer-1 filter, greedy clustering so corroboration can climb toward promotion, and a first-class `## Log What Happened` ask at SessionStart. The receipts are in `docs/improvements.md` (#72–#75).

That's the point of building inspection in: the dashboard and the audit caught a feature that *looked* shipped but wasn't earning its place. What else we have:

- **Precedent.** The architecture is Mastra's, and Mastra's Observational Memory reports **state-of-the-art LongMemEval scores (84.2% with gpt-4o, 94.9% with gpt-5-mini) at 3–6× token compression.** That's the published basis for the design.
- **A principled fix to a real, reproducible problem.** The corroboration gate targets exactly the doc-example hallucination that has bitten this project before — measured by the dashboard's quality score.
- **A measured surrounding system.** The facts, retrieval, and truth-maintenance the observations feed into are benchmarked (100% truth maintenance, the retrieval numbers above).

What we *don't* have yet, and won't pretend to: a LongMemEval-style episodic score for *our* implementation. That benchmark is the next milestone. I'd rather ship the mechanism — and the honest "here's where it was broken last month" — than quote a compression ratio off a noisy first week.

## Try it

```bash
# Add the marketplace + install the plugin
/plugin marketplace add codenamev/claude_memory
/plugin install claude-memory

# Already installed? Update + reload
/plugin marketplace update claude-memory
/reload-plugins

# Optional: turn on semantic vectors and the dashboard
claude-memory setup-vectors
claude-memory dashboard
```

Facts and observations. What's true, and what happened. Open an issue or ping me — I'd love to hear how the episodic layer behaves on *your* sessions, because that's the data the next post will be built on.
