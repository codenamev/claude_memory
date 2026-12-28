# frozen_string_literal: true

require "json"

module ClaudeMemory
  module Sweep
    # Applies the retention policy to aged transcripts: conversation is kept
    # indefinitely, everything else (tool output, harness records) is dropped.
    # Items holding no conversation are deleted.
    class ContentCondenser
      # Bounds one sweep; the rest is picked up by the next.
      BATCH_SIZE = 50
      MARKER = "condensed"

      def initialize(store)
        @store = store
        @fts = Index::LexicalFTS.new(store)
      end

      # Content that a fact cites is left whole, as its provenance.
      # @param cutoff [String] ISO 8601 time; older items are condensed
      # @return [Integer] items condensed or deleted
      def condense_before(cutoff, limit: BATCH_SIZE)
        ids = condensable(cutoff).order(:id).limit(limit).select_map(:id)
        ids.each { |id| condense(id) }
        ids.size
      end

      private

      def condensable(cutoff)
        cited = @store.provenance.exclude(content_item_id: nil).select(:content_item_id)
        @store.content_items
          .where { ingested_at < cutoff }
          .where(Sequel[{metadata_json: nil}] | ~Sequel.like(:metadata_json, "%\"#{MARKER}\":true%"))
          .exclude(id: cited)
      end

      def condense(id)
        row = @store.content_items.where(id: id).first
        conversation = Ingest::ConversationText.extract(row[:raw_text])

        @store.db.transaction do
          unindex(row)
          if conversation.empty?
            @store.content_items.where(id: id).delete
          else
            replace_text(row, conversation)
          end
        end
      end

      def replace_text(row, conversation)
        metadata = JSON.parse(row[:metadata_json] || "{}").merge(MARKER => true)
        @store.content_items.where(id: row[:id]).update(
          raw_text: conversation,
          byte_len: conversation.bytesize,
          metadata_json: JSON.generate(metadata)
        )
        @fts.index_content_item(row[:id], conversation)
      end

      def unindex(row)
        @fts.remove_content_item(row[:id], row[:raw_text])
      rescue Sequel::DatabaseError, Extralite::Error => e
        # The row may never have been indexed; retention must still apply.
        ClaudeMemory.logger.debug("ContentCondenser could not unindex item #{row[:id]}: #{e.message}")
      end
    end
  end
end
