# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe ClaudeMemory::Sweep::SecretCleanup do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, "memory.sqlite3") }
  let(:secret) { "sk-ant-api03-#{"aB3" * 20}" }

  # Writes the way earlier versions did, with nothing redacted.
  before do
    ClaudeMemory::Store::SQLiteStore.new(path).close
    db = Sequel.connect("extralite:#{path}")
    now = "2026-01-01T00:00:00Z"
    120.times do |i|
      text = (i % 40).zero? ? "run #{i} ANTHROPIC_API_KEY=#{secret} zebra" : "ordinary #{i}"
      id = db[:content_items].insert(source: "claude_code", ingested_at: now, text_hash: i.to_s, byte_len: 9, raw_text: text)
      db[:tool_calls].insert(content_item_id: id, tool_name: "Bash", tool_input: text, timestamp: now)
    end
    db.disconnect
    with_store { |store| ClaudeMemory::Index::LexicalFTS.new(store).rebuild! }
  end

  after { FileUtils.remove_entry(dir) }

  def with_store
    store = ClaudeMemory::Store::SQLiteStore.new(path)
    yield store
  ensure
    store&.close
  end

  def bytes = Dir["#{path}*"].map { |file| File.binread(file) }.join

  it "counts affected rows without changing them" do
    with_store { |store| expect(described_class.new(store).count).to eq(6) }
    expect(bytes).to include(secret)
  end

  it "redacts every table and then has nothing left to do" do
    with_store do |store|
      expect(described_class.new(store).run).to eq(redacted: 6, complete: true)
      expect(described_class.new(store).run).to eq(redacted: 0, complete: true)
      expect(store.content_items.first[:raw_text]).to eq("run 0 ANTHROPIC_API_KEY=[REDACTED:anthropic-key] zebra")
      expect(ClaudeMemory::Index::LexicalFTS.new(store).search("zebra").size).to eq(3)
    end
  end

  it "continues where it stopped when time runs out" do
    with_store do |store|
      runs = Array.new(20) { described_class.new(store).run(seconds: 0) }.take_while { |run| !run[:complete] }
      expect(runs.size).to be > 2
      expect(described_class.new(store).count).to eq(0)
    end
  end

  it "scans again when the patterns change" do
    with_store do |store|
      described_class.new(store).run
      stub_const("ClaudeMemory::Core::SecretRedactor::VERSION", 999)
      expect(described_class.new(store).complete?).to be(false)
    end
  end

  it "leaves no trace in the file after `claude-memory redact`" do
    config = instance_double(ClaudeMemory::Configuration, project_db_path: path, global_db_path: File.join(dir, "none"))
    allow(ClaudeMemory::Configuration).to receive(:new).and_return(config)
    out = StringIO.new

    expect(ClaudeMemory::Commands::RedactCommand.new(stdout: out, stderr: out).call([])).to eq(0)
    expect(out.string).to include("project: redacted 6 rows").and include("global: no database")
    expect(bytes).not_to include(secret)
    expect(bytes).not_to include(secret[13, 30].downcase)
  end
end
