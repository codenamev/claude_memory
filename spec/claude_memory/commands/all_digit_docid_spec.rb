# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "stringio"

# A docid is 8 hex characters, so about 1 in 43 has no letters and looks like a row id.
RSpec.describe "looking up a fact by an all-digit docid" do
  let(:stdout) { StringIO.new }
  let(:stderr) { StringIO.new }
  let(:tmpdir) { Dir.mktmpdir }
  let(:project_db_path) { File.join(tmpdir, ".claude", "memory.sqlite3") }
  let(:docid) { "00000002" }

  before do
    FileUtils.mkdir_p(File.dirname(project_db_path))
    config = instance_double(
      ClaudeMemory::Configuration,
      global_db_path: File.join(tmpdir, "global.sqlite3"),
      project_db_path: project_db_path,
      project_dir: tmpdir,
      claude_config_dir: File.join(tmpdir, ".claude")
    )
    allow(ClaudeMemory::Configuration).to receive(:new).and_return(config)

    with_store do |store|
      entity_id = store.find_or_create_entity(type: "repo", name: "test")
      @target = store.insert_fact(subject_entity_id: entity_id, predicate: "uses_framework", object_literal: "rails")
      # Row 2: what the docid turns into when it is read as a number.
      @other = store.insert_fact(subject_entity_id: entity_id, predicate: "uses_framework", object_literal: "sinatra")
      store.facts.where(id: @target).update(docid: docid)
      store.facts.where(id: @other).update(docid: "abcdef01")
    end
  end

  after { FileUtils.remove_entry(tmpdir) }

  def with_store
    store = ClaudeMemory::Store::SQLiteStore.new(project_db_path)
    yield store
  ensure
    store&.close
  end

  def status(id) = with_store { |store| store.facts.where(id: id).get(:status) }

  def run(command, *args) = command.new(stdout: stdout, stderr: stderr).call(args)

  it "rejects that fact, not the one with the matching row id" do
    expect(@other).to eq(2)

    expect(run(ClaudeMemory::Commands::RejectCommand, docid)).to eq(0)

    expect(status(@target)).to eq("rejected")
    expect(status(@other)).to eq("active")
  end

  it "ratifies that fact" do
    expect(run(ClaudeMemory::Commands::RatifyCommand, docid)).to eq(0)
    expect(stdout.string).to include("Ratified fact ##{@target} ")
  end

  it "explains that fact" do
    expect(run(ClaudeMemory::Commands::ExplainCommand, docid)).to eq(0)
    expect(stdout.string).to include("rails")
    expect(stdout.string).not_to include("sinatra")
  end

  it "still takes a row id, and reports an unknown number as not found" do
    expect(run(ClaudeMemory::Commands::ExplainCommand, @other.to_s)).to eq(0)
    expect(stdout.string).to include("sinatra")

    expect(run(ClaudeMemory::Commands::RejectCommand, "12345678")).to eq(1)
    expect(stderr.string).to include("not found")
  end

  it "explains by row id or docid through the store-only recall engine" do
    with_store do |store|
      recall = ClaudeMemory::Recall.new(store)
      expect(recall.explain(docid)[:fact][:id]).to eq(@target)
      expect(recall.explain(@other)[:fact][:id]).to eq(@other)
      expect(recall.explain("nope")).to be_a(ClaudeMemory::Core::NullExplanation)
    end
  end
end
