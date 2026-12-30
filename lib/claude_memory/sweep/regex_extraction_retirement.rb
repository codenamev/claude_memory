# frozen_string_literal: true

module ClaudeMemory
  module Sweep
    # Retires what the regex extractor recorded before 0.14.1. It treated any
    # technology name in a transcript, usually in tool output, as a fact about
    # the project.
    #
    # Rows are expired, never deleted: `claude-memory ratify` restores a fact,
    # and its provenance keeps protecting the transcript it cites. Facts that
    # were ratified, or that anything else also supports, are left alone.
    class RegexExtractionRetirement
      PREDICATES = %w[uses_database uses_framework uses_language deployment_platform].freeze
      LIVE_STATUSES = %w[active expiring disputed].freeze

      def initialize(store)
        @store = store
      end

      # @return [Hash] counts of retired :facts and :observations
      def run
        @store.db.transaction do
          fact_ids = guessed_facts.select_map(:id)
          @store.facts.where(id: fact_ids).update(status: "expired", expiring_since: nil)
          settle_conflicts(fact_ids)
          {facts: fact_ids.size, observations: retire_observations}
        end
      end

      private

      def transcripts
        @store.content_items.where(source: "claude_code").select(:id)
      end

      def guessed_facts
        guesses = @store.provenance.where(strength: "inferred", content_item_id: transcripts)
        support = @store.provenance.exclude(id: guesses.select(:id))

        @store.facts
          .where(status: LIVE_STATUSES, predicate: PREDICATES, reaffirmed_at: nil)
          .where(id: guesses.select(:fact_id))
          .exclude(id: support.select(:fact_id))
      end

      # A real fact may be disputed only because a guess contradicted it.
      def settle_conflicts(fact_ids)
        involved = @store.conflicts.where(status: "open")
          .where(Sequel[{fact_a_id: fact_ids}] | Sequel[{fact_b_id: fact_ids}])
        rivals = involved.select_map([:fact_a_id, :fact_b_id]).flatten.uniq - fact_ids
        involved.update(status: "resolved")

        still_contested = @store.conflicts.where(status: "open").select_map([:fact_a_id, :fact_b_id]).flatten
        @store.facts.where(id: rivals - still_contested, status: "disputed").update(status: "active")
      end

      def retire_observations
        @store.observations
          .where(status: "active", promoted_fact_id: nil, source_content_item_id: transcripts)
          .update(status: "expired", reflected_at: Time.now.utc.iso8601)
      end
    end
  end
end
