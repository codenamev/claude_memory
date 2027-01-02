# frozen_string_literal: true

require "spec_helper"
require "json"
require "tmpdir"

RSpec.describe ClaudeMemory::History do
  let(:root) { File.realpath(Dir.mktmpdir) }
  let(:project) { File.join(root, "project").tap { |dir| FileUtils.mkdir_p(File.join(dir, ".claude")) } }
  let(:db_path) { File.join(project, ".claude", "memory.sqlite3") }
  let(:store) { ClaudeMemory::Store::SQLiteStore.new(db_path) }
  let(:archive) { ClaudeMemory::History::Archive.for_database(db_path) }
  let(:recorder) { ClaudeMemory::History::Recorder.new(archive) }
  let(:logs) { File.join(root, "logs").tap { |dir| FileUtils.mkdir_p(dir) } }

  after do
    store.close
    FileUtils.remove_entry(root)
  end

  def record(type, text, day: 1, **extra)
    JSON.generate({type: type, uuid: SecureRandom.uuid, entrypoint: "cli", timestamp: "2026-05-0#{day}T10:00:00Z",
                   message: {role: type, content: text}}.merge(extra))
  end

  def transcript(id, *records)
    File.join(logs, "#{id}.jsonl").tap { |path| File.write(path, records.map { |r| "#{r}\n" }.join, mode: "a") }
  end

  def saved(name = archive.files.first) = File.read(File.join(archive.dir, name))

  describe "what is kept" do
    it "is the dated conversation, named after the day it started" do
      recorder.record(transcript("abcdef1234", record("user", "Use files"), record("assistant", "Done"), record("user", "Ship it", day: 2)))

      expect(archive.files).to eq(["2026-05-01-abcdef12.txt"])
      expect(saved).to eq("--- 2026-05-01 ---\n\nUser: Use files\n\nClaude: Done\n\n--- 2026-05-02 ---\n\nUser: Ship it\n\n")
    end

    it "does NOT include tool output, credentials, or harness notices" do
      recorder.record(transcript("s",
        record("user", [{type: "tool_result", content: "secret output"}]),
        record("user", "My key is sk-ant-api03-#{"aB3" * 20} ok"),
        record("user", "<task-notification>agent done</task-notification>"),
        record("user", "message from an agent", origin: {kind: "peer"}),
        record("assistant", "noted")))

      expect(saved).to eq("--- 2026-05-01 ---\n\nUser: My key is [REDACTED:anthropic-key] ok\n\nClaude: noted\n\n")
    end

    it "leaves out a private message and the reply to it, even when the reply arrives later" do
      path = transcript("s", record("user", "before"), record("user", "<private>my diagnosis</private>"))
      recorder.record(path)
      transcript("s", record("assistant", "About your diagnosis"), record("user", "after"))
      recorder.record(path)

      expect(saved).to include("before").and include("after")
      expect(saved).not_to match(/diagnosis/)
    end

    it "does NOT save scripted sessions" do
      recorder.record(transcript("s", record("user", "hi", entrypoint: "sdk-cli"), record("assistant", "hello", entrypoint: "sdk-cli")))
      expect(archive.files).to be_empty
    end
  end

  describe "recording a session as it grows" do
    it "adds only what is new and waits for a line to be complete" do
      path = transcript("s", record("user", "one"))
      recorder.record(path)
      File.write(path, record("user", "two")[0, 30], mode: "a")
      recorder.record(path)
      expect(saved).not_to include("two")

      File.write(path, "#{record("user", "two")[30..]}\n", mode: "a")
      2.times { recorder.record(path) }
      expect(saved.scan(/^User: .*/)).to eq(["User: one", "User: two"])
    end
  end

  describe "importing past sessions" do
    def store_chunk(session, raw)
      store.upsert_content_item(source: "claude_code", session_id: session, text_hash: SecureRandom.hex, byte_len: raw.bytesize,
        raw_text: raw, occurred_at: "2026-02-03T00:00:00Z")
    end

    it "uses transcripts, and the database for sessions whose transcript is gone" do
      transcript("on-disk1", record("user", "recent"))
      overlapping = record("user", "stored question")
      store_chunk("deleted1", overlapping)
      store_chunk("deleted1", "#{overlapping}\n#{record("assistant", "stored answer")}")
      store_chunk("condensed", "User: reduced earlier\n\nClaude: still readable")

      result = recorder.backfill(transcript_dirs: [logs, logs, "/missing"], store: store)

      expect(result).to eq(imported: 3, complete: true)
      expect(archive.files).to eq(%w[2026-02-03-condense.txt 2026-05-01-deleted1.txt 2026-05-01-on-disk1.txt])
      expect(saved("2026-05-01-deleted1.txt").scan("stored question").size).to eq(1)
      expect(saved("2026-02-03-condense.txt")).to include("still readable")
    end

    it "stops when time runs out and continues on the next call" do
      3.times { |i| transcript("session#{i}", record("user", "q#{i}")) }
      expect(recorder.backfill(transcript_dirs: [logs], seconds: -1)).to eq(imported: 0, complete: false)
      expect(recorder.backfill(transcript_dirs: [logs])).to eq(imported: 3, complete: true)
      expect(recorder.backfill(transcript_dirs: [logs])).to eq(imported: 0, complete: true)
    end

    it "does not repeat an imported session when it is resumed" do
      path = transcript("s", record("user", "one"))
      recorder.backfill(transcript_dirs: [logs])
      transcript("s", record("user", "two"))
      recorder.record(path)
      expect(saved.scan(/^User: .*/)).to eq(["User: one", "User: two"])
    end
  end

  describe "privacy of the files" do
    it "keeps them out of git and readable only by their owner" do
      system("git", "-C", project, "init", "-q")
      recorder.record(transcript("s", record("user", "hello")))
      system("git", "-C", project, "add", "-A", err: File::NULL)

      expect(`git -C #{project} ls-files`).not_to include("claude_memory")
      expect(File.stat(File.join(archive.dir, archive.files.first)).mode & 0o777).to eq(0o600)
      expect(File.stat(archive.dir).mode & 0o777).to eq(0o700)
    end
  end

  # Ripgrep is what Claude's Grep tool runs.
  describe "searching the files" do
    def search(path) = `rg --hidden --files-with-matches needle #{path} 2>/dev/null`.lines.map(&:chomp)

    # Without the second file, Claude's Grep reports no matches in this folder.
    it "hides the folder from git and project searches, and shows it to a direct search" do
      recorder.record(transcript("s", record("user", "hello")))
      expect(File.readlines(File.join(File.dirname(archive.dir), ".gitignore"), chomp: true)).to include("*")
      expect(File.readlines(File.join(archive.dir, ".ignore"), chomp: true)).to eq(["*", "!*.txt"])
    end

    it "finds them when given the folder, and not in a search of the whole project" do
      skip "ripgrep is not installed" unless system("which rg > /dev/null 2>&1")

      system("git", "-C", project, "init", "-q")
      File.write(File.join(project, "code.rb"), "needle")
      recorder.record(transcript("s", record("user", "needle")))

      expect(search(archive.dir)).to eq([File.join(archive.dir, archive.files.first)])
      expect(search(project)).to eq([File.join(project, "code.rb")])
    end
  end

  describe ClaudeMemory::History::Access do
    def section(session_dir) = described_class.new(archive, session_dir: session_dir).section

    it "says nothing when there is no history" do
      expect(section(project)).to be_nil
    end

    it "points to the files with a path relative to the session" do
      recorder.record(transcript("s", record("user", "hello")))
      expect(section(project)).to include("`.claude/claude_memory/history`").and include("1 session, 2026-05-01")
    end

    it "mirrors them into a worktree or subfolder, where they stay current" do
      path = transcript("s", record("user", "hello"))
      recorder.record(path)
      worktree = File.join(root, "worktree").tap { |dir| FileUtils.mkdir_p(dir) }
      expect(section(worktree)).to include("`.claude/claude_memory/history`")

      transcript("s", record("user", "added later"))
      recorder.record(path)
      mirrored = File.join(worktree, ".claude/claude_memory/history", archive.files.first)
      expect(File.read(mirrored)).to include("added later")
      expect(File.read(File.join(worktree, ".claude/claude_memory/.gitignore"))).to include("*")
    end
  end

  describe "through the hooks" do
    let(:env) { {"CLAUDE_PROJECT_DIR" => project, "CLAUDE_CONFIG_DIR" => File.join(root, "config")} }
    let(:handler) { ClaudeMemory::Hook::Handler.new(store, env: env) }

    def context(extra = {})
      manager = ClaudeMemory::Store::StoreManager.new(project_db_path: db_path, global_db_path: File.join(root, "global.sqlite3"))
      manager.ensure_both!
      ClaudeMemory::Hook::ContextInjector.new(manager, source: "startup", config: ClaudeMemory::Configuration.new(env.merge(extra))).generate_context
    ensure
      manager.close
    end

    it "imports past sessions when a new one starts, records it, and tells Claude" do
      transcript("earlier", record("user", "We chose files"))
      current = File.join(logs, "current.jsonl")
      expect(handler.ingest("session_id" => "current", "transcript_path" => current)[:reason]).to eq("transcript_not_found")
      expect(archive.files.size).to eq(1)

      transcript("current", record("user", "New work"))
      handler.ingest("session_id" => "current", "transcript_path" => current)
      expect(archive.files.size).to eq(2)
      expect(context).to include("## Past Conversations").and include("2 sessions")
    end

    it "does nothing when turned off" do
      env["CLAUDE_MEMORY_NO_HISTORY"] = "1"
      handler.ingest("session_id" => "s", "transcript_path" => transcript("s", record("user", "hello")))
      expect(archive.files).to be_empty
      expect(context).to be_nil
    end

    it "does not stop ingestion when history cannot be written" do
      allow(ClaudeMemory::History::Recorder).to receive(:new).and_raise(Errno::EACCES)
      result = handler.ingest("session_id" => "s", "transcript_path" => transcript("s", record("user", "hello")))
      expect(result[:status]).to eq(:ingested)
    end
  end
end
