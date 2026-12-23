# frozen_string_literal: true

require "spec_helper"
require "sequel"
require "sequel/extensions/migration"
require "fileutils"
require "tmpdir"

# Upgrade path to v22 from the schemas shipped by 0.12.x (v18) and 0.13.x (v20).
# v21 adds the fact-lifecycle columns. v22 rebuilds ingestion_metrics, so its
# rows must survive the copy.
[18, 20].each do |from_version|
  RSpec.describe "Schema upgrade from v#{from_version} to v22" do
    let(:temp_dir) { Dir.mktmpdir }
    let(:db_path) { File.join(temp_dir, "memory.sqlite3") }
    let(:migrations_path) { File.expand_path("../../../../db/migrations", __dir__) }
    let(:now) { Time.now.utc.iso8601 }

    after { FileUtils.rm_rf(temp_dir) }

    before do
      db = Sequel.connect("extralite:#{db_path}")
      Sequel::Migrator.run(db, migrations_path, target: from_version)
      entity_id = db[:entities].insert(type: "repo", canonical_name: "fixture", slug: "repo:fixture", created_at: now)
      content_id = db[:content_items].insert(
        source: "fixture", ingested_at: now, text_hash: "0" * 64, byte_len: 100, project_path: "/fixture"
      )
      fact_id = db[:facts].insert(
        subject_entity_id: entity_id, predicate: "uses_database", object_literal: "sqlite", status: "active",
        valid_from: now, created_at: now, scope: "project", project_path: "/fixture", docid: "abadcafe"
      )
      db[:provenance].insert(fact_id: fact_id, content_item_id: content_id, strength: "stated")
      db[:ingestion_metrics].insert(
        content_item_id: content_id, input_tokens: 10, output_tokens: 5, facts_extracted: 1, created_at: now
      )
      db.disconnect
    end

    def with_store
      store = ClaudeMemory::Store::SQLiteStore.new(db_path)
      yield store
    ensure
      store&.close
    end

    it "reaches the current schema and stays there on re-open" do
      2.times do
        with_store do |store|
          expect(store.db[:schema_info].get(:version)).to eq(ClaudeMemory::Store::SQLiteStore::SCHEMA_VERSION)
        end
      end
    end

    it "preserves facts, provenance, and rebuilt ingestion metrics" do
      with_store do |store|
        fact = store.facts.first
        expect(fact).to include(object_literal: "sqlite", status: "active", reaffirmed_at: nil, expiring_since: nil)
        expect(store.db[:provenance].where(fact_id: fact[:id]).count).to eq(1)
        expect(store.db[:ingestion_metrics].first).to include(input_tokens: 10, output_tokens: 5, facts_extracted: 1)
      end
    end

    it "cascades ingestion metrics when their content item is deleted" do
      with_store do |store|
        store.db[:provenance].delete
        store.db[:content_items].delete
        expect(store.db[:ingestion_metrics].count).to eq(0)
      end
    end
  end
end
