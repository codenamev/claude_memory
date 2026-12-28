# frozen_string_literal: true

module ClaudeMemory
  module Resolve
    # Truth maintenance engine that processes distilled extractions into stored facts.
    # Wraps entity resolution, fact insertion, supersession, and conflict detection
    # in a single database transaction.
    #
    # @example
    #   resolver = Resolver.new(store)
    #   result = resolver.apply(extraction, content_item_id: 42, scope: "project")
    #   result[:facts_created]   #=> 3
    #   result[:facts_superseded] #=> 1
    class Resolver
      # @param store [Store::SQLiteStore] backing database for reads and writes
      def initialize(store)
        @store = store
      end

      # Apply a distilled extraction, resolving each fact against existing knowledge.
      # Facts may be inserted, reinforce an existing fact, supersede old facts, or
      # create a conflict when the resolution is ambiguous.
      #
      # @param extraction [#entities, #facts] distilled extraction with entities and facts
      # @param content_item_id [Integer, nil] source content item for provenance
      # @param occurred_at [String, nil] ISO 8601 timestamp (defaults to now)
      # @param project_path [String, nil] project path for scoped facts
      # @param scope [String] default scope for facts ("project" or "global")
      # @return [Hash] counts keyed by :entities_created, :facts_created,
      #   :facts_superseded, :conflicts_created, :provenance_created,
      #   :observations_created, plus :fact_ids (see below)
      def apply(extraction, content_item_id: nil, occurred_at: nil, project_path: nil, scope: "project")
        occurred_at ||= Time.now.utc.iso8601

        result = {
          entities_created: 0,
          facts_created: 0,
          facts_superseded: 0,
          conflicts_created: 0,
          provenance_created: 0,
          observations_created: 0,
          # Ids of the facts each input touched (insert/reinforce/conflict),
          # positionally aligned with extraction.facts — so callers like the
          # promotion bridge don't have to re-query for what the resolver
          # already knows. Entries are `nil` where the fact was discarded or
          # lost a conflict, so consumers wanting only real ids must `.compact`.
          fact_ids: []
        }

        # Wrap entire extraction in a single transaction for better concurrency
        # This reduces database lock time compared to per-fact transactions
        @store.db.transaction do
          entity_ids = resolve_entities(extraction.entities)
          result[:entities_created] = entity_ids.size

          extraction.facts.each do |fact_data|
            outcome = resolve_fact(fact_data, entity_ids, content_item_id, occurred_at,
              project_path: project_path, scope: scope)
            result[:facts_created] += outcome[:created]
            result[:facts_superseded] += outcome[:superseded]
            result[:conflicts_created] += outcome[:conflicts]
            result[:provenance_created] += outcome[:provenance]
            result[:fact_ids] << outcome[:fact_id]
          end

          # Episodic layer: persist observations alongside facts. Append-only,
          # no truth maintenance — observations accumulate; the Reflector
          # consolidates them later. Older extractions (and the empty default)
          # carry no observations, so fact behavior is unchanged.
          result[:observations_created] = persist_observations(
            extraction, content_item_id, occurred_at, project_path: project_path, scope: scope
          )
        end

        result
      end

      private

      # Write each observation candidate from the extraction as an episodic
      # row. scope_hint is advisory and never overrides the resolver-determined
      # scope (the same discipline facts follow).
      def persist_observations(extraction, content_item_id, occurred_at, project_path:, scope:)
        candidates = extraction.respond_to?(:observations) ? extraction.observations : []
        candidates.each do |obs|
          @store.insert_observation(
            body: obs[:body],
            kind: obs[:kind] || "event",
            priority: obs[:priority] || Domain::Observation::INFO,
            scope: scope,
            project_path: (scope == "global") ? nil : project_path,
            source_content_item_id: content_item_id,
            observed_at: occurred_at
          )
        end
        candidates.size
      end

      def resolve_entities(entities)
        entity_ids = {}
        entities.uniq { |e| [e[:type], e[:name]] }.each do |e|
          id = @store.find_or_create_entity(type: e[:type], name: e[:name])
          entity_ids[e[:name]] = id
        end
        entity_ids
      end

      def resolve_fact(fact_data, entity_ids, content_item_id, occurred_at, project_path:, scope:)
        # Canonicalize drift-prone predicate synonyms (has_convention →
        # convention, primary_language → uses_language) before anything
        # else looks at the predicate.
        original_predicate = fact_data[:predicate]
        canonical = PredicatePolicy.canonicalize(original_predicate)
        if canonical != original_predicate
          ClaudeMemory.logger.debug("resolve",
            message: "Canonicalized predicate",
            from: original_predicate,
            to: canonical)
          fact_data = fact_data.merge(predicate: canonical)
        end

        log_novel_predicate(canonical) unless PredicatePolicy.known_predicates.include?(canonical)

        subject_id = resolve_subject(fact_data, entity_ids)
        existing_facts = @store.facts_for_slot(subject_id, fact_data[:predicate], status: Domain::Fact::CURRENT_STATUSES)
        resolution = determine_resolution(existing_facts, fact_data, entity_ids)

        apply_resolution(resolution, fact_data, subject_id, entity_ids, content_item_id, occurred_at, existing_facts,
          project_path: project_path, scope: scope)
      end

      def log_novel_predicate(predicate)
        ClaudeMemory.logger.warn("resolve",
          message: "Novel predicate encountered",
          predicate: predicate,
          hint: "add to PredicatePolicy::POLICIES or PredicatePolicy::SYNONYMS to canonicalize")
      end

      def resolve_subject(fact_data, entity_ids)
        entity_ids[fact_data[:subject]] ||
          @store.find_or_create_entity(type: "repo", name: fact_data[:subject])
      end

      def determine_resolution(existing_facts, fact_data, entity_ids)
        return :insert if existing_facts.empty?

        # Always reinforce on an exact match — works for both single- and
        # multi-value predicates. Without this check, multi-value predicates
        # like uses_language and uses_framework accumulated an identical
        # fact every ingest cycle (one ruby fact per Stop hook), because
        # the old :insert fast-path for multi-value never looked at the
        # existing set.
        object_entity_id = entity_ids[fact_data[:object]]
        matching = existing_facts.find { |f| values_match?(f, fact_data[:object], object_entity_id) }
        return :reinforce if matching

        # No exact match: for multi-value predicates the new object is
        # genuinely a new coexisting value. For single-value, either the
        # user signaled supersession ("now we use X instead"), the new
        # claim is example text (silently discarded), or the new claim
        # contradicts the current one (conflict).
        if PredicatePolicy.single?(fact_data[:predicate])
          return :supersede if supersession_signal?(fact_data)
          return :discard if example_text_quote?(fact_data)
          :conflict
        else
          :insert
        end
      end

      # Single-cardinality stack predicates extracted from CLAUDE.md-style
      # example text ('e.g., "this app uses PostgreSQL"') used to create a
      # disputed fact + conflict row every ingest cycle. The
      # ReferenceMaterialDetector handles this for the MCP
      # `store_extraction` path; the resolver-side guard catches the same
      # pattern when Layer-1 NullDistiller produces a stack fact from
      # documentation text. Added 2026-05-21 audit Phase 3.6.
      EXAMPLE_QUOTE_PATTERNS = [
        /\b(?:e\.?g\.?|i\.?e\.?|for example|for instance|such as)[,:]?\s/i,
        /\(\s*(?:e\.?g\.?|i\.?e\.?)[,.]/i
      ].freeze

      def example_text_quote?(fact_data)
        quote = fact_data[:quote].to_s
        return false if quote.empty?
        EXAMPLE_QUOTE_PATTERNS.any? { |re| quote.match?(re) }
      end

      def apply_resolution(resolution, fact_data, subject_id, entity_ids, content_item_id, occurred_at, existing_facts, project_path:, scope:)
        case resolution
        when :reinforce
          apply_reinforcement(existing_facts, fact_data, entity_ids, content_item_id)
        when :conflict
          apply_conflict(existing_facts, fact_data, subject_id, content_item_id, occurred_at,
            project_path: project_path, scope: scope)
        when :discard
          # Silently drop the fact — its quote looked like documentation
          # example text against a single-cardinality predicate that
          # already has a confirmed value. Returning zero across the
          # board keeps the resolver-result accounting consistent.
          {created: 0, superseded: 0, conflicts: 0, provenance: 0, fact_id: nil}
        else
          apply_insert(fact_data, subject_id, entity_ids, content_item_id, occurred_at, existing_facts, resolution,
            project_path: project_path, scope: scope)
        end
      end

      def apply_reinforcement(existing_facts, fact_data, entity_ids, content_item_id)
        object_entity_id = entity_ids[fact_data[:object]]
        matching = existing_facts.find { |f| values_match?(f, fact_data[:object], object_entity_id) }
        add_provenance(matching[:id], content_item_id, fact_data)
        {created: 0, superseded: 0, conflicts: 0, provenance: 1, fact_id: matching[:id]}
      end

      def apply_conflict(existing_facts, fact_data, subject_id, content_item_id, occurred_at, project_path:, scope:)
        # Before creating a new disputed fact + conflict row, check whether
        # we've already recorded this exact contradiction against the same
        # active slot. Without this guard, every re-extraction of the losing
        # value produced a new disputed fact + conflict row — the production
        # DB accumulated 11 identical sqlite-vs-postgresql conflict rows that
        # way. facts_for_slot defaults to status="active", so the existing
        # disputed fact stayed invisible until we explicitly asked for it.
        existing_disputed = @store.facts_for_slot(subject_id, fact_data[:predicate], status: "disputed")
        matching = existing_disputed.find { |f| values_match?(f, fact_data[:object], nil) }
        if matching
          add_provenance(matching[:id], content_item_id, fact_data)
          return {created: 0, superseded: 0, conflicts: 0, provenance: 1, fact_id: matching[:id]}
        end

        disputed_fact_id = create_conflict(existing_facts.first[:id], fact_data, subject_id, content_item_id, occurred_at,
          project_path: project_path, scope: scope)
        {created: 0, superseded: 0, conflicts: 1, provenance: 0, fact_id: disputed_fact_id}
      end

      def apply_insert(fact_data, subject_id, entity_ids, content_item_id, occurred_at, existing_facts, resolution, project_path:, scope:)
        superseded_count = 0
        if resolution == :supersede
          supersede_facts(existing_facts, occurred_at)
          superseded_count = existing_facts.size
        end

        fact_id = insert_new_fact(fact_data, subject_id, entity_ids, occurred_at,
          project_path: project_path, scope: scope)
        link_superseded_facts(fact_id, existing_facts) if superseded_count > 0
        add_provenance(fact_id, content_item_id, fact_data)

        {created: 1, superseded: superseded_count, conflicts: 0, provenance: 1, fact_id: fact_id}
      end

      def insert_new_fact(fact_data, subject_id, entity_ids, occurred_at, project_path:, scope:)
        # The fact's scope MUST match the store it's being written to.
        # The distiller may emit scope_hint: "global" when text matches
        # patterns like "always" / "my preference", but scope_hint is
        # advisory — it doesn't route the write. Honoring it as a scope
        # override produced "scope=global" rows inside the project DB
        # (orphaned facts that were never visible to global recall). Users
        # who want a project fact in global memory use `claude-memory
        # promote`, which does the proper cross-store copy.
        fact_project = (scope == "global") ? nil : project_path

        @store.insert_fact(
          subject_entity_id: subject_id,
          predicate: fact_data[:predicate],
          object_entity_id: entity_ids[fact_data[:object]],
          object_literal: fact_data[:object],
          polarity: fact_data[:polarity] || "positive",
          confidence: fact_data[:confidence] || 1.0,
          valid_from: occurred_at,
          scope: scope,
          project_path: fact_project
        )
      end

      def link_superseded_facts(new_fact_id, old_facts)
        old_facts.each do |old_fact|
          @store.insert_fact_link(from_fact_id: new_fact_id, to_fact_id: old_fact[:id], link_type: "supersedes")
        end
      end

      def supersession_signal?(fact_data)
        (fact_data[:strength] == "stated") ||
          fact_data.fetch(:supersedes, false)
      end

      def values_match?(existing_fact, object_val, object_entity_id)
        existing_fact[:object_literal]&.downcase == object_val&.downcase ||
          (object_entity_id && existing_fact[:object_entity_id] == object_entity_id)
      end

      def supersede_facts(facts, occurred_at)
        facts.each do |fact|
          @store.update_fact(fact[:id], status: "superseded", valid_to: occurred_at)
        end
      end

      def create_conflict(existing_fact_id, new_fact_data, subject_id, content_item_id, occurred_at, project_path:, scope:)
        # Already within transaction from resolve_fact
        new_fact_id = @store.insert_fact(
          subject_entity_id: subject_id,
          predicate: new_fact_data[:predicate],
          object_literal: new_fact_data[:object],
          polarity: new_fact_data[:polarity] || "positive",
          confidence: new_fact_data[:confidence] || 1.0,
          status: "disputed",
          valid_from: occurred_at,
          scope: scope,
          project_path: project_path
        )

        @store.insert_conflict(
          fact_a_id: existing_fact_id,
          fact_b_id: new_fact_id,
          notes: "Contradicting #{new_fact_data[:predicate]} claims"
        )

        add_provenance(new_fact_id, content_item_id, new_fact_data)
        new_fact_id
      end

      def add_provenance(fact_id, content_item_id, fact_data)
        @store.insert_provenance(
          fact_id: fact_id,
          content_item_id: content_item_id,
          quote: fact_data[:quote],
          strength: fact_data[:strength] || "stated",
          line_start: fact_data[:line_start],
          line_end: fact_data[:line_end]
        )
      end
    end
  end
end
