# frozen_string_literal: true

module ClaudeMemory
  module Index
    class IndexQuery
      def initialize(store, options)
        @store = store
        @options = options
        @fts = LexicalFTS.new(store)
      end

      def execute
        # Query 1: Search FTS for content IDs (1 query)
        content_ids = search_content

        return [] if content_ids.empty?

        # Query 2: Batch fetch ALL provenance records (1 query, not N!)
        provenance_by_content = fetch_all_provenance(content_ids)

        # Query 3: Batch fetch facts with entities (1 query, not N!)
        facts = fetch_facts(provenance_by_content.values.flatten.map { |row| row[:fact_id] }.uniq)
          .to_h { |fact| [fact[:id], fact] }

        # Pure logic: rank facts, best source first (no I/O)
        by_source = content_ids.map do |id|
          provenance_by_content.fetch(id, []).filter_map { |row| facts[row[:fact_id]] }.uniq
        end
        Core::FactRelevance.rank(by_source.reject(&:empty?), @options.query_text)
          .first(@options.limit).map { |fact, _score| build_entry(fact) }
      end

      private

      def search_content
        # Fetch 3x limit of content to ensure enough facts after deduplication
        @fts.search(@options.query_text, limit: @options.limit * 3)
      end

      def fetch_all_provenance(content_ids)
        # Batch query: fetch ALL provenance records at once using WHERE IN
        # This replaces N individual queries (one per content_id)
        @store.recallable_provenance
          .select(:fact_id, :content_item_id)
          .where(content_item_id: content_ids)
          .all
          .group_by { |p| p[:content_item_id] }
      end

      def fetch_facts(fact_ids)
        # Batch query: fetch ALL facts at once using WHERE IN
        # This replaces N individual queries (one per fact_id)
        @store.facts
          .left_join(:entities, id: :subject_entity_id)
          .select(
            Sequel[:facts][:id],
            Sequel[:facts][:docid],
            Sequel[:facts][:predicate],
            Sequel[:facts][:object_literal],
            Sequel[:facts][:status],
            Sequel[:facts][:scope],
            Sequel[:facts][:confidence],
            Sequel[:entities][:canonical_name].as(:subject_name)
          )
          .where(Sequel[:facts][:id] => fact_ids)
          .all
      end

      def build_entry(fact)
        {
          id: fact[:id],
          docid: fact[:docid],
          subject: fact[:subject_name],
          predicate: fact[:predicate],
          object_preview: truncate_preview(fact[:object_literal]),
          status: fact[:status],
          scope: fact[:scope],
          confidence: fact[:confidence],
          token_estimate: Core::TokenEstimator.estimate_fact(fact),
          source: @options.source
        }
      end

      def truncate_preview(text)
        return nil if text.nil?
        return text if text.length <= 50
        text[0, 50]
      end
    end
  end
end
