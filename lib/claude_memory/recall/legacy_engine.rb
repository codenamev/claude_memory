# frozen_string_literal: true

module ClaudeMemory
  class Recall
    # Query engine for legacy single-store mode.
    # Operates directly on one SQLiteStore with local scope filtering.
    class LegacyEngine
      include QueryCore

      def initialize(store, fts:, embedding_generator:, project_path:)
        @store = store
        @fts = fts
        @embedding_generator = embedding_generator
        @project_path = project_path
      end

      def query(query_text, limit:, scope:, include_raw_text: false, intent: nil)
        effective_query = intent_augmented_query(query_text, intent)
        content_ids = @fts.search(effective_query, limit: limit * 3)
        return [] if content_ids.empty?

        facts = rank_facts(@store, effective_query, content_ids).map(&:first)
          .select { |fact| fact_matches_scope?(fact, scope) }.first(limit)
        return [] if facts.empty?

        selected_fact_ids = facts.map { |fact| fact[:id] }
        facts_by_id = facts.to_h { |fact| [fact[:id], fact] }
        receipts_by_fact_id = batch_find_receipts(@store, selected_fact_ids)

        facts_with_provenance = selected_fact_ids.map do |fact_id|
          {
            fact: facts_by_id[fact_id],
            receipts: receipts_by_fact_id[fact_id] || []
          }
        end

        sort_by_scope_priority(facts_with_provenance)
      end

      def query_index(query_text, limit:, scope:, intent: nil)
        effective_query = intent_augmented_query(query_text, intent)
        options = Index::QueryOptions.new(
          query_text: effective_query,
          limit: limit,
          scope: :all,
          source: :legacy
        )

        query = Index::IndexQuery.new(@store, options)
        results = query.execute

        results.select do |result|
          fact = Core::FactQueryBuilder.find_fact(@store, result[:id])
          fact && fact_matches_scope?(fact, scope)
        end
      end

      def fact_graph(fact_id, depth:, scope:)
        Core::FactGraph.build(@store, fact_id, depth: depth)
      end

      def explain(fact_id_or_docid, scope:)
        fact_id = resolve_fact_identifier(@store, fact_id_or_docid)
        explain_from_store(@store, fact_id)
      end

      def changes(since:, limit:, scope:)
        ds = @store.facts
          .select(:id, :docid, :subject_entity_id, :predicate, :object_literal, :status, :created_at, :scope, :project_path)
          .where { created_at >= since }
          .order(Sequel.desc(:created_at))
          .limit(limit)

        ds = apply_scope_filter(ds, scope)
        ds.all
      end

      def conflicts(scope:)
        all_conflicts = @store.open_conflicts
        return all_conflicts if scope == SCOPE_ALL

        all_conflicts.select do |conflict|
          fact_a = Core::FactQueryBuilder.find_fact(@store, conflict[:fact_a_id])
          fact_b = Core::FactQueryBuilder.find_fact(@store, conflict[:fact_b_id])

          fact_matches_scope?(fact_a, scope) || fact_matches_scope?(fact_b, scope)
        end
      end

      def facts_by_branch(branch_name, limit:, scope:)
        facts_by_context_single(@store, :git_branch, branch_name, limit: limit, source: :legacy)
      end

      def facts_by_directory(cwd, limit:, scope:)
        facts_by_context_single(@store, :cwd, cwd, limit: limit, source: :legacy)
      end

      def facts_by_tool(tool_name, limit:, scope:)
        facts_by_tool_single(@store, tool_name, limit: limit, source: :legacy)
      end

      def query_semantic(text, limit:, scope:, mode:, explain: false, intent: nil)
        effective_text = intent_augmented_query(text, intent)
        query_semantic_single(@store, effective_text, limit: limit, mode: mode, source: :legacy, explain: explain,
          skip_fts_shortcut: !intent.nil?)
      end

      def query_concepts(concepts, limit:, scope:)
        query_concepts_single(@store, concepts, limit: limit, source: :legacy)
      end
    end
  end
end
