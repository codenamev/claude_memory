# frozen_string_literal: true

require "fileutils"
require "open3"
require "tmpdir"
require "timeout"

RSpec.describe ClaudeMemory::Store::SQLiteStore, "concurrency" do
  let(:db_path) { File.join(Dir.tmpdir, "claude_memory_concurrency_#{Process.pid}.sqlite3") }

  after do
    FileUtils.rm_f(db_path)
    FileUtils.rm_f("#{db_path}-wal")
    FileUtils.rm_f("#{db_path}-shm")
  end

  describe "multi-process database access" do
    # This spec reproduces the real-world failure:
    #   - Multiple hook processes try to connect simultaneously
    #   - "database is locked" error occurs at connection time
    #
    # The error occurs because:
    # 1. Extralite/Sequel runs PRAGMA statements in connect_sqls during connection
    # 2. PRAGMA journal_mode = WAL requires a lock
    # 3. Multiple processes trying to set WAL mode simultaneously can fail
    #
    # From the error: "Ran 3 stop hooks" - Claude Code runs multiple hooks
    # in parallel, and they all try to open the database at the same moment.

    it "allows multiple simultaneous connections from separate processes" do
      # First, create the database so WAL mode is already set
      setup_store = described_class.new(db_path)
      entity_id = setup_store.find_or_create_entity(type: "test", name: "project")
      setup_store.insert_fact(
        subject_entity_id: entity_id,
        predicate: "test_predicate",
        object_literal: "test_value"
      )
      setup_store.close

      # Fresh processes, as Claude Code starts hooks. Forking this one instead
      # shares the native library's state and can deadlock.
      script = <<~RUBY
        require "claude_memory"
        db_path, index = ARGV
        store = ClaudeMemory::Store::SQLiteStore.new(db_path)
        store.transaction_with_retry do
          store.upsert_content_item(source: "hook_\#{index}", session_id: "test-session",
            text_hash: "hash_\#{index}", byte_len: 100, raw_text: "content from hook \#{index}")
        end
        puts "success:\#{store.content_items.count}"
        store.close
      RUBY
      lib = File.expand_path("../../../lib", __dir__)

      results = Timeout.timeout(45) do # busy_timeout is 30s, give some headroom
        Array.new(3) do |i|
          Thread.new { Open3.capture2e(RbConfig.ruby, "-I", lib, "-e", script, db_path, i.to_s).first.strip }
        end.map(&:value)
      end

      # All 3 hook processes should succeed
      results.each_with_index do |result, i|
        expect(result).to start_with("success:"),
          "Hook process #{i + 1} failed: #{result}"
      end
    end

    # Claude Code runs a session's hooks in parallel, so a new project's database
    # is opened by several processes before any of them has set it up.
    it "lets several processes open a database that does not exist yet" do
      script = 'require "claude_memory"; s = ClaudeMemory::Store::SQLiteStore.new(ARGV[0]); puts s.schema_version; s.close'
      lib = File.expand_path("../../../lib", __dir__)

      results = Timeout.timeout(60) do
        Array.new(6) do
          Thread.new { Open3.capture2e(RbConfig.ruby, "-I", lib, "-e", script, db_path).first.strip }
        end.map(&:value)
      end

      expect(results).to all(eq(described_class::SCHEMA_VERSION.to_s))
    end

    it "allows read access while another process writes (WAL mode)" do
      # Skip on Ruby 4.0+ due to fork + Extralite native extension compatibility issues
      # The main concurrent access test above (45s timeout) validates core behavior
      skip "Fork + Extralite unstable on Ruby 4.0+" if RUBY_VERSION >= "4.0"

      # In WAL mode, readers don't block writers and vice versa
      # This tests that a child process can read while parent does writes
      setup_store = described_class.new(db_path)
      entity_id = setup_store.find_or_create_entity(type: "test", name: "project")
      setup_store.insert_fact(
        subject_entity_id: entity_id,
        predicate: "initial",
        object_literal: "value"
      )
      setup_store.close

      writer_store = described_class.new(db_path)
      reader_pipe, writer_pipe = IO.pipe

      # Fork a reader process
      child_pid = fork do
        reader_pipe.close

        begin
          reader_store = described_class.new(db_path)
          # Just read - should never be blocked by writes in WAL mode
          count = reader_store.facts.count
          reader_store.close
          writer_pipe.puts "success:#{count}"
        rescue Sequel::DatabaseConnectionError, Sequel::DatabaseError, Extralite::Error => e
          writer_pipe.puts "error:#{e.class}:#{e.message}"
        ensure
          writer_pipe.close
        end
      end

      writer_pipe.close

      # Do some writes while child is reading
      5.times do |i|
        writer_store.transaction_with_retry do
          writer_store.db[:facts].insert(
            subject_entity_id: entity_id,
            predicate: "write_#{i}",
            object_literal: "value",
            status: "active",
            confidence: 1.0,
            created_at: Time.now.utc.iso8601,
            scope: "project",
            docid: "wal_#{i}"
          )
        end
      end

      result = nil
      Timeout.timeout(5) do
        Process.wait(child_pid)
        result = reader_pipe.read.strip
      end
      reader_pipe.close

      expect(result).to start_with("success:"),
        "Reader process failed: #{result}"

      writer_store.close
    end

    it "handles WAL checkpoint during concurrent access" do
      # Skip on Ruby 4.0+ due to fork + Extralite native extension compatibility issues
      # The main concurrent access test above (45s timeout) validates core behavior
      skip "Fork + Extralite unstable on Ruby 4.0+" if RUBY_VERSION >= "4.0"

      setup_store = described_class.new(db_path)
      entity_id = setup_store.find_or_create_entity(type: "test", name: "project")
      setup_store.insert_fact(
        subject_entity_id: entity_id,
        predicate: "test",
        object_literal: "value"
      )
      setup_store.close

      # One process checkpoints while another tries to connect
      checkpoint_store = described_class.new(db_path)

      reader, writer = IO.pipe

      pid = fork do
        reader.close
        sleep 0.01 # Let checkpoint start

        begin
          hook_store = described_class.new(db_path)
          count = hook_store.facts.count
          hook_store.close
          writer.puts "success:#{count}"
        rescue Sequel::DatabaseConnectionError, Sequel::DatabaseError, Extralite::Error => e
          writer.puts "error:#{e.class}:#{e.message}"
        ensure
          writer.close
        end
      end

      writer.close

      # Run checkpoint (can briefly lock database)
      checkpoint_store.checkpoint_wal

      result = nil
      Timeout.timeout(5) do
        Process.wait(pid)
        result = reader.read.strip
      end
      reader.close

      expect(result).to start_with("success:"),
        "Hook process failed during checkpoint: #{result}"

      checkpoint_store.close
    end
  end
end
