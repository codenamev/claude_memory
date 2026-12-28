# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

# Contract: ingesting a transcript records it and nothing more. Facts come from
# a model or a person, never from pattern matching over transcript text.
RSpec.describe ClaudeMemory::Hook::Handler, "ingest does NOT extract facts" do
  let(:dir) { Dir.mktmpdir }
  let(:store) { ClaudeMemory::Store::SQLiteStore.new(File.join(dir, "memory.sqlite3")) }
  let(:transcript_path) { File.join(dir, "transcript.jsonl") }

  after do
    store.close
    FileUtils.remove_entry(dir)
  end

  it "stores the transcript without creating facts, entities, or observations" do
    File.write(transcript_path, "We decided to use PostgreSQL with Rails on AWS. We always use tabs. " * 10)

    result = described_class.new(store).ingest(
      "session_id" => "s1", "transcript_path" => transcript_path, "project_path" => dir
    )

    expect(result[:status]).to eq(:ingested)
    expect(store.content_items.count).to eq(1)
    expect([store.facts, store.entities, store.observations].map(&:count)).to eq([0, 0, 0])
    expect(store.count_undistilled(min_length: 200)).to eq(1)
  end
end
