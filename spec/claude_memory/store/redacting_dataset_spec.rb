# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe "Credential redaction on write" do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, "memory.sqlite3") }
  let(:store) { ClaudeMemory::Store::SQLiteStore.new(path) }
  let(:secret) { "sk-ant-api03-#{"aB3" * 20}" }

  after do
    store.close
    FileUtils.remove_entry(dir)
  end

  def saved_bytes
    store.checkpoint_wal
    Dir["#{path}*"].map { |file| File.binread(file) }.join
  end

  it "covers insert, update, multi_insert, and upsert on any table" do
    store.db[:meta].insert(key: "a", value: "x #{secret}")
    store.db[:meta].multi_insert([{key: "b", value: secret}])
    store.db[:meta].import([:key, :value], [["c", secret]])
    store.set_meta("d", secret)
    store.db[:meta].where(key: "a").update(value: "y #{secret}")

    expect(store.db[:meta].where(key: %w[a b c d]).select_order_map(:value).uniq)
      .to eq(["[REDACTED:anthropic-key]", "y [REDACTED:anthropic-key]"])
  end

  it "covers what a model saves, and the search index" do
    manager = ClaudeMemory::Store::StoreManager.new(project_db_path: path, global_db_path: File.join(dir, "global.sqlite3"))
    manager.ensure_both!
    ClaudeMemory::MCP::Tools.new(manager).call("memory.store_extraction", {
      "facts" => [{"subject" => "repo", "predicate" => "reference", "object" => "Key is #{secret}", "quote" => secret}],
      "observations" => [{"body" => "Set the key #{secret} today", "kind" => "event", "priority" => 1}]
    })
    manager.close

    expect(saved_bytes).to include("[REDACTED:anthropic-key]")
    expect(saved_bytes).not_to include(secret)
    expect(ClaudeMemory::Index::LexicalFTS.new(store).search("api03")).to be_empty
  end

  it "covers transcripts and tool calls, including input that gets shortened" do
    command = "#{"x" * 960} #{secret}"
    record = {type: "assistant", message: {content: [
      {type: "tool_use", name: "Bash", input: {command: command}},
      {type: "tool_use", name: "Bash", input: {command: "echo <secret>my diary</secret>"}}
    ]}}
    transcript = File.join(dir, "t.jsonl")
    File.write(transcript, JSON.generate(record))
    ClaudeMemory::Hook::Handler.new(store).ingest("session_id" => "s", "transcript_path" => transcript, "project_path" => dir)

    expect(store.tool_calls.count).to eq(2)
    expect(saved_bytes).not_to include("sk-ant")
    expect(saved_bytes).not_to include("my diary")
  end

  it "leaves other values alone" do
    store.db[:meta].insert(key: "n", value: nil)
    expect(store.db[:meta].where(key: "n").get(:value)).to be_nil
  end

  it "lets only the owner read the database" do
    store
    expect(File.stat(path).mode & 0o777).to eq(0o600)
  end
end
