# frozen_string_literal: true

require "spec_helper"
require "securerandom"
require "tmpdir"

RSpec.describe ClaudeMemory::Sweep::RegexExtractionRetirement do
  let(:dir) { Dir.mktmpdir }
  let(:store) { ClaudeMemory::Store::SQLiteStore.new(File.join(dir, "memory.sqlite3")) }
  let(:retirement) { described_class.new(store) }

  after do
    store.close
    FileUtils.remove_entry(dir)
  end

  def content(source)
    store.upsert_content_item(source: source, text_hash: SecureRandom.hex(32), byte_len: 4, raw_text: "text")
  end

  def fact(predicate, object, source: "claude_code", strength: "inferred", status: "active", **attrs)
    entity_id = store.find_or_create_entity(type: "repo", name: "repo")
    id = store.insert_fact(subject_entity_id: entity_id, predicate: predicate, object_literal: object, status: status)
    store.facts.where(id: id).update(attrs) if attrs.any?
    store.insert_provenance(fact_id: id, content_item_id: content(source), quote: object, strength: strength)
    id
  end

  def status(id) = store.facts.where(id: id).get(:status)

  it "expires stack facts guessed from transcripts, keeping the rows and provenance" do
    ids = [fact("uses_framework", "django"), fact("uses_database", "redis", status: "disputed")]

    expect(retirement.run[:facts]).to eq(2)
    expect(ids.map { |id| status(id) }).to eq(%w[expired expired])
    expect(store.provenance.where(fact_id: ids).count).to eq(2)
  end

  it "does NOT touch model-written, ratified, or independently supported facts" do
    stated = fact("uses_database", "sqlite", source: "mcp_extraction", strength: "stated")
    ratified = fact("uses_language", "ruby", reaffirmed_at: "2026-12-01T00:00:00Z")
    supported = fact("uses_framework", "rails")
    store.insert_provenance(fact_id: supported, content_item_id: content("mcp_extraction"), quote: "rails", strength: "stated")
    decision = fact("decision", "Use Rails")

    expect(retirement.run[:facts]).to eq(0)
    expect([stated, ratified, supported, decision].map { |id| status(id) }.uniq).to eq(["active"])
  end

  it "does not undo a later ratification" do
    id = fact("uses_framework", "rails")
    retirement.run
    store.ratify_fact(id)

    expect(retirement.run[:facts]).to eq(0)
    expect(status(id)).to eq("active")
  end

  it "resolves conflicts with guesses and restores the real fact they disputed" do
    guess = fact("uses_database", "redis")
    real = fact("uses_database", "sqlite", source: "mcp_extraction", strength: "stated", status: "disputed")
    store.insert_conflict(fact_a_id: guess, fact_b_id: real)

    retirement.run

    expect(store.open_conflicts).to be_empty
    expect(status(real)).to eq("active")
  end

  it "leaves a fact disputed while a real conflict remains" do
    guess = fact("uses_database", "redis")
    first = fact("uses_database", "sqlite", source: "mcp_extraction", strength: "stated", status: "disputed")
    second = fact("uses_database", "mysql", source: "mcp_extraction", strength: "stated")
    store.insert_conflict(fact_a_id: guess, fact_b_id: first)
    store.insert_conflict(fact_a_id: second, fact_b_id: first)

    retirement.run

    expect(status(first)).to eq("disputed")
    expect(store.open_conflicts.size).to eq(1)
  end

  it "expires scraped observations but keeps model-written and promoted ones" do
    scraped = store.insert_observation(body: "scraped", source_content_item_id: content("claude_code"))
    written = store.insert_observation(body: "written", source_content_item_id: content("mcp_extraction"))
    promoted = store.insert_observation(body: "promoted", source_content_item_id: content("claude_code"))
    store.mark_observation_promoted(promoted, fact_id: fact("decision", "x"))

    expect(retirement.run[:observations]).to eq(1)
    expect(store.observations.where(id: [scraped, written, promoted]).order(:id).select_map(:status))
      .to eq(%w[expired active active])
  end
end
