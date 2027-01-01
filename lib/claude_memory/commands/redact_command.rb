# frozen_string_literal: true

module ClaudeMemory
  module Commands
    # Removes credentials that earlier versions saved. New text is redacted as it
    # is written; the sweep also works through old text a little at a time.
    class RedactCommand < BaseCommand
      def call(args)
        opts = parse_options(args, {scope: "all", dry_run: false}) do |o|
          OptionParser.new do |parser|
            parser.banner = "Usage: claude-memory redact [--dry-run] [--scope SCOPE]"
            parser.on("--scope SCOPE", %w[all global project], "all (default), global, or project") { |v| o[:scope] = v }
            parser.on("--dry-run", "Count affected rows without changing them") { o[:dry_run] = true }
          end
        end
        return 1 if opts.nil?

        config = Configuration.new
        {"global" => config.global_db_path, "project" => config.project_db_path}.each do |label, path|
          next unless ["all", label].include?(opts[:scope])

          File.exist?(path) ? process(label, path, opts[:dry_run]) : stdout.puts("#{label}: no database")
        end
        0
      end

      private

      def process(label, path, dry_run)
        store = Store::SQLiteStore.new(path)
        cleanup = Sweep::SecretCleanup.new(store)
        return stdout.puts("#{label}: #{cleanup.count} rows hold credentials") if dry_run

        redacted = cleanup.run[:redacted]
        erase_remnants(store) if redacted.positive?
        stdout.puts "#{label}: redacted #{redacted} rows"
      ensure
        store&.close
      end

      # Replaced text survives in the search index, free pages, and the
      # write-ahead log until they are rebuilt.
      def erase_remnants(store)
        Index::LexicalFTS.new(store).rebuild!
        store.db.run("VACUUM")
        store.checkpoint_wal
      end
    end
  end
end
