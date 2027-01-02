# frozen_string_literal: true

require "tmpdir"
require "fileutils"

RSpec.describe ClaudeMemory::Ingest::Ingester do
  let(:db_path) { File.join(Dir.tmpdir, "ingester_test_#{Process.pid}.sqlite3") }
  let(:transcript_path) { File.join(Dir.tmpdir, "transcript_#{Process.pid}.jsonl") }
  let(:store) { ClaudeMemory::Store::SQLiteStore.new(db_path) }
  let(:ingester) { described_class.new(store) }

  before { File.write(transcript_path, "") }

  after do
    store.close
    FileUtils.rm_f(db_path)
    FileUtils.rm_f(transcript_path)
  end

  describe "#ingest" do
    it "returns no_change for empty transcript" do
      result = ingester.ingest(source: "claude_code", session_id: "sess-1", transcript_path: transcript_path)
      expect(result[:status]).to eq(:no_change)
      expect(result[:bytes_read]).to eq(0)
    end

    it "ingests new content and updates cursor" do
      File.write(transcript_path, "first chunk\n")
      result = ingester.ingest(source: "claude_code", session_id: "sess-1", transcript_path: transcript_path)

      expect(result[:status]).to eq(:ingested)
      expect(result[:bytes_read]).to eq(12)
      expect(result[:content_id]).to be > 0

      cursor = store.get_delta_cursor("sess-1", transcript_path)
      expect(cursor).to eq(12)
    end

    it "ingests only delta on subsequent calls" do
      File.write(transcript_path, "first\n")
      ingester.ingest(source: "claude_code", session_id: "sess-1", transcript_path: transcript_path)

      sleep 1.01  # Ensure mtime changes (filesystem has 1-second resolution)
      File.write(transcript_path, "first\nsecond\n")
      result = ingester.ingest(source: "claude_code", session_id: "sess-1", transcript_path: transcript_path)

      expect(result[:status]).to eq(:ingested)
      expect(result[:bytes_read]).to eq(7)
    end

    it "returns no_change when no new content" do
      File.write(transcript_path, "content\n")
      ingester.ingest(source: "claude_code", session_id: "sess-1", transcript_path: transcript_path)

      result = ingester.ingest(source: "claude_code", session_id: "sess-1", transcript_path: transcript_path)
      # With incremental sync, unchanged files are skipped based on mtime
      expect(result[:status]).to eq(:skipped)
      expect(result[:reason]).to eq("unchanged")
    end

    it "handles file shrinking (compaction)" do
      File.write(transcript_path, "very long content\n")
      ingester.ingest(source: "claude_code", session_id: "sess-1", transcript_path: transcript_path)

      sleep 1.01  # Ensure mtime changes (filesystem has 1-second resolution)
      File.write(transcript_path, "short\n")
      result = ingester.ingest(source: "claude_code", session_id: "sess-1", transcript_path: transcript_path)

      expect(result[:status]).to eq(:ingested)
      expect(result[:bytes_read]).to eq(6)
    end

    it "is idempotent for same content" do
      File.write(transcript_path, "content\n")
      result1 = ingester.ingest(source: "claude_code", session_id: "sess-1", transcript_path: transcript_path)
      id1 = result1[:content_id]

      store.update_delta_cursor("sess-1", transcript_path, 0)

      # Touch the file to update mtime (must wait long enough for filesystem to register change)
      sleep 1.01
      FileUtils.touch(transcript_path)

      # With incremental sync + mtime changed, should re-ingest from cursor position
      result2 = ingester.ingest(source: "claude_code", session_id: "sess-1", transcript_path: transcript_path)

      # Should get the same content_id back (content deduplication)
      expect(result2[:status]).to eq(:ingested)
      expect(result2[:content_id]).to eq(id1)
    end

    context "privacy tag stripping" do
      it "excludes entire session when <private> tag is present" do
        File.write(transcript_path, "Public <private>Secret API key</private> Public")

        result = ingester.ingest(
          source: "test",
          session_id: "sess-123",
          transcript_path: transcript_path
        )

        expect(result[:status]).to eq(:skipped)
        expect(result[:reason]).to eq("session_excluded")
        expect(store.content_items.count).to eq(0)
      end

      it "excludes entire session when exclusion tags are present" do
        File.write(transcript_path, "A <private>X</private> B <no-memory>Y</no-memory> C <secret>Z</secret> D")

        result = ingester.ingest(
          source: "test",
          session_id: "sess-123",
          transcript_path: transcript_path
        )

        # <private> triggers session exclusion before <secret> stripping occurs
        expect(result[:status]).to eq(:skipped)
        expect(result[:reason]).to eq("session_excluded")
      end

      it "strips secret tags (non-exclusion) from ingested content" do
        File.write(transcript_path, "Public <secret>API_KEY=abc123</secret> Content")

        result = ingester.ingest(
          source: "test",
          session_id: "sess-123",
          transcript_path: transcript_path
        )

        expect(result[:status]).to eq(:ingested)
        item = store.content_items.where(id: result[:content_id]).first
        expect(item[:raw_text]).to eq("Public  Content")
        expect(item[:raw_text]).not_to include("API_KEY")
      end

      it "strips claude-memory-context system tags" do
        File.write(transcript_path, "New <claude-memory-context>Old context</claude-memory-context> Content")

        result = ingester.ingest(
          source: "test",
          session_id: "sess-123",
          transcript_path: transcript_path
        )

        item = store.content_items.where(id: result[:content_id]).first
        expect(item[:raw_text]).to eq("New  Content")
        expect(item[:raw_text]).not_to include("Old context")
      end

      it "preserves content without privacy tags" do
        File.write(transcript_path, "No privacy tags in this content")

        result = ingester.ingest(
          source: "test",
          session_id: "sess-123",
          transcript_path: transcript_path
        )

        item = store.content_items.where(id: result[:content_id]).first
        expect(item[:raw_text]).to eq("No privacy tags in this content")
      end

      it "excludes entire session with multiline private content" do
        content = <<~TEXT
          Config:
          <private>
          API_KEY=secret123
          PASSWORD=pass456
          </private>
          Public config
        TEXT

        File.write(transcript_path, content)

        result = ingester.ingest(
          source: "test",
          session_id: "sess-123",
          transcript_path: transcript_path
        )

        expect(result[:status]).to eq(:skipped)
        expect(result[:reason]).to eq("session_excluded")
        expect(store.content_items.count).to eq(0)
      end
    end

    context "session exclusion markers" do
      it "skips ingestion when <no-memory> tag is present" do
        File.write(transcript_path, "Some content <no-memory>DO NOT INDEX</no-memory> more content")

        result = ingester.ingest(
          source: "test",
          session_id: "sess-123",
          transcript_path: transcript_path
        )

        expect(result[:status]).to eq(:skipped)
        expect(result[:reason]).to eq("session_excluded")
        expect(result[:bytes_read]).to eq(0)
        expect(store.content_items.count).to eq(0)
      end

      it "skips ingestion when <private> tag is present" do
        File.write(transcript_path, "Sensitive <private>secret data</private> session")

        result = ingester.ingest(
          source: "test",
          session_id: "sess-123",
          transcript_path: transcript_path
        )

        expect(result[:status]).to eq(:skipped)
        expect(result[:reason]).to eq("session_excluded")
        expect(store.content_items.count).to eq(0)
      end

      it "advances cursor past excluded content" do
        File.write(transcript_path, "<no-memory>skip this</no-memory>")

        ingester.ingest(
          source: "test",
          session_id: "sess-123",
          transcript_path: transcript_path
        )

        # Cursor should advance so we don't re-check this content
        cursor = store.get_delta_cursor("sess-123", transcript_path)
        expect(cursor).to be > 0
      end

      context "when a hook runs between a private message and its reply" do
        def say(speaker, text, **extra)
          record = {type: speaker, message: {role: speaker, content: text}, **extra}
          File.open(transcript_path, "a") { |file| file.puts(JSON.generate(record)) }
        end

        def ingest
          ingester.ingest(source: "test", session_id: "sess-123", transcript_path: transcript_path)
        end

        def stored = store.content_items.select_map(:raw_text).join

        %w[private no-memory].each do |tag|
          it "leaves out the reply to a <#{tag}> message" do
            say("user", "<#{tag}>my diagnosis</#{tag}>")
            ingest
            say("assistant", "About your diagnosis")

            expect(ingest[:reason]).to eq("session_excluded")
            expect(stored).to eq("")
          end
        end

        it "keeps what follows the next prompt" do
          say("user", "<private>my diagnosis</private>")
          ingest
          say("assistant", "About your diagnosis")
          say("user", "back to work")
          say("assistant", "ready")
          ingest

          expect(stored).to include("back to work", "ready")
          expect(stored).not_to include("diagnosis")
        end

        it "is not ended by a tool result or a notice from the harness" do
          say("user", "<private>my diagnosis</private>")
          ingest
          say("user", [{type: "tool_result", content: "lab values"}])
          say("user", "<task-notification>done</task-notification>")
          ingest
          say("assistant", "About your diagnosis")
          ingest

          expect(stored).to eq("")
        end

        it "keeps a late reply to an ordinary message" do
          say("user", "<private>my diagnosis</private>")
          say("user", "r\u00e9sum\u00e9 the work")
          ingest
          say("assistant", "working on it")
          ingest

          expect(stored).to include("working on it")
        end
      end

      it "skips ingestion when <claude-memory-self> tag is present" do
        File.write(transcript_path, "Distiller output <claude-memory-self>meta-conversation</claude-memory-self> result")

        result = ingester.ingest(
          source: "test",
          session_id: "sess-123",
          transcript_path: transcript_path
        )

        expect(result[:status]).to eq(:skipped)
        expect(result[:reason]).to eq("session_excluded")
        expect(store.content_items.count).to eq(0)
      end

      it "still ingests content without exclusion markers" do
        File.write(transcript_path, "Normal content without markers")

        result = ingester.ingest(
          source: "test",
          session_id: "sess-123",
          transcript_path: transcript_path
        )

        expect(result[:status]).to eq(:ingested)
        expect(store.content_items.count).to eq(1)
      end
    end

    context "project scoping" do
      it "stores project_path from explicit parameter" do
        File.write(transcript_path, "content\n")
        result = ingester.ingest(
          source: "claude_code",
          session_id: "sess-1",
          transcript_path: transcript_path,
          project_path: "/path/to/my-project"
        )

        expect(result[:project_path]).to eq("/path/to/my-project")

        row = store.content_items.where(id: result[:content_id]).first
        expect(row[:project_path]).to eq("/path/to/my-project")
      end

      it "detects project_path from CLAUDE_PROJECT_DIR env var" do
        env = {"CLAUDE_PROJECT_DIR" => "/env/project/path"}
        ingester_with_env = described_class.new(store, env: env)

        File.write(transcript_path, "content\n")
        result = ingester_with_env.ingest(
          source: "claude_code",
          session_id: "sess-1",
          transcript_path: transcript_path
        )

        expect(result[:project_path]).to eq("/env/project/path")
      end

      it "falls back to Dir.pwd when no env var" do
        env = {}
        ingester_with_env = described_class.new(store, env: env)

        File.write(transcript_path, "content\n")
        result = ingester_with_env.ingest(
          source: "claude_code",
          session_id: "sess-1",
          transcript_path: transcript_path
        )

        expect(result[:project_path]).to eq(Dir.pwd)
      end
    end

    context "retry logic" do
      it "retries on database busy errors with exponential backoff" do
        File.write(transcript_path, "test content\n")

        attempt_count = 0
        allow(store.db).to receive(:transaction).and_wrap_original do |method, *args, &block|
          attempt_count += 1
          if attempt_count < 3
            raise Extralite::BusyError.new("database is locked")
          end
          method.call(*args, &block)
        end

        result = ingester.ingest(
          source: "claude_code",
          session_id: "sess-1",
          transcript_path: transcript_path
        )

        expect(result[:status]).to eq(:ingested)
        expect(attempt_count).to eq(3)
      end

      it "raises after max retry attempts" do
        File.write(transcript_path, "test content\n")

        allow(store.db).to receive(:transaction).and_raise(
          Extralite::BusyError.new("database is locked")
        )

        expect {
          ingester.ingest(
            source: "claude_code",
            session_id: "sess-1",
            transcript_path: transcript_path
          )
        }.to raise_error(StandardError, /Ingestion failed/)
      end

      it "retries on Sequel::DatabaseError with 'database is locked' message" do
        File.write(transcript_path, "test content\n")

        attempt_count = 0
        allow(store.db).to receive(:transaction).and_wrap_original do |method, *args, &block|
          attempt_count += 1
          if attempt_count < 3
            # Simulate the exact error from the hooks: Sequel wrapping Extralite::Error
            raise Sequel::DatabaseError.new("database is locked")
          end
          method.call(*args, &block)
        end

        result = ingester.ingest(
          source: "claude_code",
          session_id: "sess-1",
          transcript_path: transcript_path
        )

        expect(result[:status]).to eq(:ingested)
        expect(attempt_count).to eq(3)
      end
    end
  end
end
