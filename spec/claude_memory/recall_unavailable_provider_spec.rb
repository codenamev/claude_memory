# frozen_string_literal: true

require "spec_helper"
require "digest"
require "tmpdir"

RSpec.describe ClaudeMemory::Recall, "when the configured embedding provider cannot load" do
  let(:dir) { Dir.mktmpdir }
  let(:store) { ClaudeMemory::Store::SQLiteStore.new(File.join(dir, "memory.sqlite3")) }
  let(:recall) { described_class.new(store, env: {}) }

  before do
    allow(ClaudeMemory::Embeddings).to receive(:resolve).and_raise(LoadError, "fastembed gem is required")
    allow(ClaudeMemory.logger).to receive(:warn)

    text = "We use PostgreSQL for storage"
    content_id = store.upsert_content_item(
      source: "test", text_hash: Digest::SHA256.hexdigest(text), byte_len: text.bytesize, raw_text: text
    )
    ClaudeMemory::Index::LexicalFTS.new(store).index_content_item(content_id, text)
    subject_id = store.find_or_create_entity(type: "repo", name: "repo")
    fact_id = store.insert_fact(subject_entity_id: subject_id, predicate: "uses_database", object_literal: "postgresql")
    store.insert_provenance(fact_id: fact_id, content_item_id: content_id, quote: text, strength: "stated")
  end

  after do
    store.close
    FileUtils.remove_entry(dir)
  end

  it "warns once, naming the missing gem" do
    recall.query_semantic("PostgreSQL")
    recall.query_semantic("PostgreSQL")
    expect(ClaudeMemory.logger).to have_received(:warn).with(/fastembed gem is required/).once
  end

  it "still answers from full-text search in hybrid mode" do
    objects = recall.query_semantic("PostgreSQL", mode: :both).map { |r| r[:fact][:object_literal] }
    expect(objects).to eq(["postgresql"])
  end

  it "returns no results for vector-only searches rather than using another model" do
    expect(recall.query_semantic("PostgreSQL", mode: :vector)).to eq([])
    expect(recall.query_concepts(%w[PostgreSQL storage])).to eq([])
  end
end
