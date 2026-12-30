# frozen_string_literal: true

require "json"

module ClaudeMemory
  module Sweep
    # Redacts credentials saved before 0.14.4, or before the current patterns.
    # Remembers its place, so it can work through a large database a little at a
    # time and does nothing once finished.
    class SecretCleanup
      COLUMNS = {
        content_items: %i[raw_text metadata_json],
        tool_calls: %i[tool_input tool_result compressed_summary],
        facts: %i[object_literal],
        provenance: %i[quote],
        observations: %i[body],
        entities: %i[canonical_name],
        entity_aliases: %i[alias],
        conflicts: %i[notes],
        activity_events: %i[detail_json],
        moment_feedback: %i[note],
        otel_events: %i[attributes_json],
        otel_traces: %i[attributes_json]
      }.freeze
      META_KEY = "secret_cleanup"
      BATCH_SIZE = 50

      def initialize(store)
        @store = store
        @db = store.db
        @fts = Index::LexicalFTS.new(store)
      end

      # @param seconds [Numeric, nil] stop after this long; nil runs to the end
      # @return [Hash] :redacted rows, and whether every row has been :complete
      def run(seconds: nil)
        deadline = seconds && now + seconds
        redacted = 0
        until (progress = load_progress)["complete"]
          redacted += clean_batch(progress)
          break if deadline && now >= deadline
        end
        {redacted: redacted, complete: load_progress["complete"]}
      end

      def complete? = load_progress["complete"]

      # @return [Integer] rows holding a credential; changes nothing
      def count
        tables.sum do |table, columns|
          @db[table].select(:id, *columns).order(:id).paged_each(rows_per_fetch: BATCH_SIZE).count { |row| dirty?(row, columns) }
        end
      end

      private

      def tables
        @tables ||= COLUMNS.filter_map do |table, columns|
          next unless @db.table_exists?(table)

          present = columns & @db.schema(table).map(&:first)
          [table, present] if present.any?
        end.to_h
      end

      def clean_batch(progress)
        table = progress["table"]&.to_sym || tables.keys.first
        rows = @db[table].where { id > progress["after"] }.order(:id).limit(BATCH_SIZE).select(:id, *tables.fetch(table)).all

        dirty = rows.select { |row| dirty?(row, tables.fetch(table)) }
        @db.transaction do
          dirty.each { |row| clean(table, row) }
          save_progress(table, rows)
        end
        dirty.size
      end

      def dirty?(row, columns) = columns.any? { |column| Core::SecretRedactor.secret?(row[column].to_s) }

      # The dataset redacts what it writes, so writing the row back is enough.
      def clean(table, row)
        unindex(row) if table == :content_items && row[:raw_text]
        @db[table].where(id: row[:id]).update(row.except(:id).compact)
        @fts.index_content_item(row[:id], row[:raw_text]) if table == :content_items && row[:raw_text]
      end

      def unindex(row)
        @fts.remove_content_item(row[:id], row[:raw_text])
      rescue Sequel::DatabaseError, Extralite::Error => e
        ClaudeMemory.logger.debug("SecretCleanup could not unindex item #{row[:id]}: #{e.message}")
      end

      def load_progress
        saved = JSON.parse(@store.get_meta(META_KEY) || "{}")
        return saved if saved["version"] == Core::SecretRedactor::VERSION

        {"version" => Core::SecretRedactor::VERSION, "table" => nil, "after" => 0, "complete" => false}
      end

      def save_progress(table, rows)
        following = tables.keys[tables.keys.index(table) + 1]
        progress = if rows.size == BATCH_SIZE then {table: table, after: rows.last[:id], complete: false}
        elsif following then {table: following, after: 0, complete: false}
        else {table: nil, after: 0, complete: true}
        end
        @store.set_meta(META_KEY, JSON.generate(progress.merge(version: Core::SecretRedactor::VERSION)))
      end

      def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
