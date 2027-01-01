# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe ClaudeMemory::Infrastructure::GitPrivacy do
  let(:repo) { File.realpath(Dir.mktmpdir) }
  let(:db_path) { File.join(repo, ".claude", "memory.sqlite3") }
  let(:privacy) { described_class.new(db_path) }

  before do
    git("init", "-q")
    # A developer may already ignore the file globally.
    git("config", "core.excludesFile", File::NULL)
    FileUtils.mkdir_p(File.dirname(db_path))
    File.write(db_path, "db")
  end

  after { FileUtils.remove_entry(repo) }

  def git(*args) = system("git", "-C", repo, *args, out: File::NULL, err: File::NULL)

  def changes = `git -C #{repo} status --porcelain`

  it "ignores an exposed database and its sidecar files without changing project files" do
    File.write("#{db_path}-wal", "wal")
    expect(privacy.status).to eq(:exposed)
    expect(privacy.protect!).to be(true)

    git("add", "-A")
    expect(privacy.status).to eq(:ignored)
    expect(changes).to eq("")
  end

  it "adds nothing when the project already ignores it" do
    File.write(File.join(repo, ".gitignore"), ".claude/\n")
    expect(privacy.protect!).to be(false)
  end

  it "reports a tracked database, which ignoring cannot fix" do
    git("add", "-f", ".claude/memory.sqlite3")
    expect(privacy.status).to eq(:tracked)
    expect(privacy.protect!).to be(false)
  end

  it "does nothing outside a repository" do
    Dir.mktmpdir { |dir| expect(described_class.new(File.join(dir, "memory.sqlite3")).status).to eq(:outside) }
  end

  it "protects a new project database as soon as it is created" do
    File.delete(db_path)
    manager = ClaudeMemory::Store::StoreManager.new(project_db_path: db_path, global_db_path: File.join(repo, "g.sqlite3"))
    manager.ensure_project!
    manager.close
    expect(privacy.status).to eq(:ignored)
  end

  it "makes doctor warn about a tracked database" do
    File.delete(db_path)
    ClaudeMemory::Store::SQLiteStore.new(db_path).close
    git("add", "-f", ".claude/memory.sqlite3")
    result = ClaudeMemory::Commands::Checks::PrivacyCheck.new(db_path, "project").call
    expect(result[:status]).to eq(:warning)
    expect(result[:warnings].join).to include("git rm --cached").and include("claude-memory redact")
  end
end
