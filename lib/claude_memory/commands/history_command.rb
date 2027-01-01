# frozen_string_literal: true

module ClaudeMemory
  module Commands
    # Shows the project's saved conversations, and imports older ones.
    class HistoryCommand < BaseCommand
      def call(args)
        opts = parse_options(args, {import: false}) do |o|
          OptionParser.new do |parser|
            parser.banner = "Usage: claude-memory history [--import]"
            parser.on("--import", "Import every past session now, instead of a few at a time") { o[:import] = true }
          end
        end
        return 1 if opts.nil?

        config = Configuration.new
        archive = History::Archive.for_database(config.project_db_path)
        return failure("History is turned off by CLAUDE_MEMORY_NO_HISTORY.") unless config.history_enabled?

        import(archive, config) if opts[:import]
        report(archive)
        0
      end

      private

      def import(archive, config)
        store = Store::SQLiteStore.new(config.project_db_path) if File.exist?(config.project_db_path)
        result = History::Recorder.new(archive).backfill(transcript_dirs: [config.transcript_dir], store: store)
        stdout.puts "Imported #{result[:imported]} sessions"
      ensure
        store&.close
      end

      def report(archive)
        files = archive.files
        return stdout.puts("No conversations saved yet. Run with --import to add past sessions.") if files.empty?

        size = files.sum { |name| File.size(File.join(archive.dir, name)) }
        stdout.puts "#{files.size} sessions, #{files.first[0, 10]} to #{files.last[0, 10]}, #{(size / 1048576.0).round(1)} MB"
        stdout.puts archive.dir
      end
    end
  end
end
