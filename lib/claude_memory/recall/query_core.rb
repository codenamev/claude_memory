# frozen_string_literal: true

module ClaudeMemory
  class Recall
    # Shared store-level query logic used by both LegacyEngine and DualEngine.
    # All methods take a `store` parameter — no direct access to @legacy_store or @manager.
    module QueryCore
      private

      # Augment a query with intent context for disambiguation.
      # Intent is appended to the query to steer search without replacing the original.
      #
      # @param query_text [String] Original search query
      # @param intent [String, nil] Optional intent to disambiguate (e.g., "migration", "performance")
      # @return [String] Augmented query text, or original if no intent
      def intent_augmented_query(query_text, intent)
        return query_text if intent.nil? || intent.to_s.strip.empty?

        "#{query_text} #{intent.to_s.strip}"
      end

      def query_single_store(store, query_text, limit:, source:, include_raw_text: false)
        fts = Index::LexicalFTS.new(store)
        content_ids = fts.search(query_text, limit: limit * 3)
        return [] if content_ids.empty?

        ranked = rank_facts(store, query_text, content_ids).first(limit)
        return [] if ranked.empty?

        ordered_fact_ids = ranked.map { |fact, _score| fact[:id] }
        facts_by_id = ranked.to_h { |fact, _score| [fact[:id], fact] }
        receipts_by_fact_id = batch_find_receipts(store, ordered_fact_ids, include_raw_text: include_raw_text)

        Core::ResultBuilder.build_results(
          ordered_fact_ids,
          facts_by_id: facts_by_id,
          receipts_by_fact_id: receipts_by_fact_id,
          source: source
        )
      end

      # Facts cited by the matching content, ranked by their own text.
      # @param content_ids [Array<Integer>] best match first
      # @return [Array<Array(Hash, Float)>] facts with scores, best first
      def rank_facts(store, query_text, content_ids)
        cited = store.recallable_provenance
          .where(content_item_id: content_ids)
          .select(:fact_id, :content_item_id)
          .all
          .group_by { |row| row[:content_item_id] }
        facts = batch_find_facts(store, cited.values.flatten.map { |row| row[:fact_id] }.uniq)
        by_source = content_ids.map { |id| cited.fetch(id, []).filter_map { |row| facts[row[:fact_id]] }.uniq }

        Core::FactRelevance.rank(by_source.reject(&:empty?), query_text)
      end

      def query_index_single_store(store, query_text, limit:, source:)
        options = Index::QueryOptions.new(
          query_text: query_text,
          limit: limit,
          scope: :all,
          source: source
        )

        query = Index::IndexQuery.new(store, options)
        query.execute
      end

      def facts_by_context_single(store, column, value, limit:, source:)
        content_ids = store.content_items
          .where(column => value)
          .select(:id)
          .map { |row| row[:id] }

        return [] if content_ids.empty?

        fact_ids = store.recallable_provenance
          .where(content_item_id: content_ids)
          .select(:fact_id)
          .distinct
          .map { |row| row[:fact_id] }

        return [] if fact_ids.empty?

        facts_by_id = batch_find_facts(store, fact_ids)
        receipts_by_fact_id = batch_find_receipts(store, fact_ids)

        results = Core::ResultBuilder.build_results(
          fact_ids,
          facts_by_id: facts_by_id,
          receipts_by_fact_id: receipts_by_fact_id,
          source: source
        )
        results.take(limit)
      end

      def facts_by_tool_single(store, tool_name, limit:, source:)
        content_ids = store.tool_calls
          .where(tool_name: tool_name)
          .select(:content_item_id)
          .distinct
          .map { |row| row[:content_item_id] }

        return [] if content_ids.empty?

        fact_ids = store.recallable_provenance
          .where(content_item_id: content_ids)
          .select(:fact_id)
          .distinct
          .map { |row| row[:fact_id] }

        return [] if fact_ids.empty?

        facts_by_id = batch_find_facts(store, fact_ids)
        receipts_by_fact_id = batch_find_receipts(store, fact_ids)

        results = Core::ResultBuilder.build_results(
          fact_ids,
          facts_by_id: facts_by_id,
          receipts_by_fact_id: receipts_by_fact_id,
          source: source
        )
        results.take(limit)
      end

      def query_semantic_single(store, text, limit:, mode:, source:, explain: false, skip_fts_shortcut: false)
        vector_results = []
        text_results = []

        if mode == :text || mode == :both
          text_results = search_by_fts(store, text, limit, source)
        end

        if mode == :vector || mode == :both
          # When intent is provided, disable the BM25 shortcut so vector search
          # always runs — the intent may shift relevance beyond what FTS captures.
          skip_vector = !skip_fts_shortcut && mode == :both && strong_fts_signal?(store, text)
          vector_results = search_by_vector(store, text, limit, source) unless skip_vector
        end

        merge_search_results(vector_results, text_results, limit, explain: explain)
      end

      def query_concepts_single(store, concepts, limit:, source:)
        concept_results = concepts.map do |concept|
          search_by_vector(store, concept, limit * 5, source)
        end

        Core::ConceptRanker.rank_by_concepts(concept_results, limit)
      end

      # Explain / fact lookup helpers

      def resolve_fact_identifier(store, identifier)
        return identifier if identifier.is_a?(Integer)

        str = identifier.to_s
        return str.to_i if str.match?(/\A\d+\z/)

        fact = Core::FactQueryBuilder.find_fact_by_docid(store, str)
        fact ? fact[:id] : nil
      end

      def explain_from_store(store, fact_id)
        fact = Core::FactQueryBuilder.find_fact(store, fact_id)
        return Core::NullExplanation.new unless fact

        {
          fact: fact,
          receipts: Core::FactQueryBuilder.find_receipts(store, fact_id),
          superseded_by: Core::FactQueryBuilder.find_superseded_by(store, fact_id),
          supersedes: Core::FactQueryBuilder.find_supersedes(store, fact_id),
          conflicts: Core::FactQueryBuilder.find_conflicts(store, fact_id)
        }
      end

      def fetch_changes(store, since, limit)
        Core::FactQueryBuilder.fetch_changes(store, since, limit)
      end

      # Batch helpers

      def batch_find_facts(store, fact_ids)
        Core::FactQueryBuilder.batch_find_facts(store, fact_ids)
          .reject { |_id, fact| Domain::Fact::WITHDRAWN_STATUSES.include?(fact[:status]) }
      end

      def batch_find_receipts(store, fact_ids, include_raw_text: false)
        Core::FactQueryBuilder.batch_find_receipts(store, fact_ids, include_raw_text: include_raw_text)
      end

      # Vector search helpers

      def search_by_vector(store, query_text, limit, source)
        query_embedding = @embedding_generator.generate(query_text)
        return [] unless query_embedding

        vec_index = store.vector_index
        if vec_index.available?
          return search_by_vector_native(store, vec_index, query_embedding, limit, source)
        end

        search_by_vector_fallback(store, query_embedding, limit, source)
      end

      def search_by_vector_native(store, vec_index, query_embedding, limit, source)
        matches = vec_index.search(query_embedding, k: limit)
        return [] if matches.empty?

        fact_ids = matches.map { |m| m[:fact_id] }
        facts_by_id = batch_find_facts(store, fact_ids)
        receipts_by_fact_id = batch_find_receipts(store, fact_ids)

        Core::ResultBuilder.build_results_with_scores(
          matches,
          facts_by_id: facts_by_id,
          receipts_by_fact_id: receipts_by_fact_id,
          source: source
        )
      end

      def search_by_vector_fallback(store, query_embedding, limit, source)
        facts_data = store.facts_with_embeddings(limit: 5000)
        return [] if facts_data.empty?

        unique_candidates, fact_groups = dedup_candidates(facts_data)
        return [] if unique_candidates.empty?

        top_unique = Embeddings::Similarity.top_k(query_embedding, unique_candidates, limit)
        top_matches = fan_out_matches(top_unique, fact_groups, limit)

        fact_ids = top_matches.map { |m| m[:candidate][:fact_id] }
        facts_by_id = batch_find_facts(store, fact_ids)
        receipts_by_fact_id = batch_find_receipts(store, fact_ids)

        Core::ResultBuilder.build_results_with_scores(
          top_matches,
          facts_by_id: facts_by_id,
          receipts_by_fact_id: receipts_by_fact_id,
          source: source
        )
      end

      def dedup_candidates(facts_data)
        groups = {}
        unique = {}

        facts_data.each do |row|
          key = row[:embedding_json]
          if unique.key?(key)
            groups[key] << row[:id]
          else
            candidate = Core::EmbeddingCandidateBuilder.parse_candidate(row)
            next unless candidate
            unique[key] = candidate
            groups[key] = [row[:id]]
          end
        end

        [unique.values, groups]
      end

      def fan_out_matches(top_unique, fact_groups, limit)
        results = []
        top_unique.each do |match|
          candidate = match[:candidate]
          similarity = match[:similarity]

          group_key = fact_groups.find { |_key, ids| ids.include?(candidate[:fact_id]) }&.first
          next unless group_key

          fact_groups[group_key].each do |fact_id|
            results << {
              candidate: candidate.merge(fact_id: fact_id),
              similarity: similarity
            }
            break if results.size >= limit
          end
          break if results.size >= limit
        end

        results
      end

      # FTS helpers

      def search_by_fts(store, query_text, limit, source)
        fts = Index::LexicalFTS.new(store)
        ranked_results = fts.search_with_ranks(query_text, limit: limit * 2)

        return [] if ranked_results.empty?

        ranked = rank_facts(store, query_text, ranked_results.map { |r| r[:content_item_id] }).first(limit)
        return [] if ranked.empty?

        receipts_by_fact_id = batch_find_receipts(store, ranked.map { |fact, _score| fact[:id] })
        Core::ResultBuilder.build_results_with_scores(
          text_similarities(ranked),
          facts_by_id: ranked.to_h { |fact, _score| [fact[:id], fact] },
          receipts_by_fact_id: receipts_by_fact_id,
          source: source
        )
      end

      # Scales scores to 0.1..1.0. A fact found only through its source text
      # still counts as a weak match.
      def text_similarities(ranked)
        best = ranked.first.last
        ranked.map do |fact, score|
          {fact_id: fact[:id], similarity: best.positive? ? 0.1 + 0.9 * score / best : 0.1}
        end
      end

      def merge_search_results(vector_results, text_results, limit, explain: false)
        Core::FactRanker.merge_search_results(vector_results, text_results, limit, explain: explain)
      end

      # Content ranks only speak for a fact when the best match cites just one.
      def strong_fts_signal?(store, query_text)
        ranked_results = Index::LexicalFTS.new(store).search_with_ranks(query_text, limit: 5)
        return false unless Recall::ExpansionDetector.strong_fts_signal?(ranked_results)

        store.recallable_provenance.where(content_item_id: ranked_results.first[:content_item_id])
          .distinct.select_map(:fact_id).size == 1
      end

      # Scope helpers

      def fact_matches_scope?(fact, scope)
        Core::ScopeFilter.matches?(fact, scope, @project_path)
      end

      def apply_scope_filter(dataset, scope)
        Core::ScopeFilter.apply_to_dataset(dataset, scope, @project_path)
      end

      def sort_by_scope_priority(facts_with_provenance)
        Core::FactRanker.sort_by_scope_priority(facts_with_provenance, @project_path)
      end

      # Dedup helpers

      def dedupe_and_sort(results, limit)
        Core::FactRanker.dedupe_and_sort(results, limit)
      end

      def dedupe_and_sort_index(results, limit)
        Core::FactRanker.dedupe_and_sort_index(results, limit)
      end

      def dedupe_by_fact_id(results, limit)
        Core::FactRanker.dedupe_by_fact_id(results, limit)
      end
    end
  end
end
