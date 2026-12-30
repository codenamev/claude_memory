# frozen_string_literal: true

module ClaudeMemory
  module Commands
    module Checks
      # Warns when a database could leak: tracked by git, or not yet cleaned of
      # credentials saved by earlier versions.
      class PrivacyCheck
        TRACKED = "git tracks this database, which holds full session transcripts. Run " \
          "`git rm --cached .claude/memory.sqlite3*`, commit, and check whether it was ever pushed or packaged."
        EXPOSED = "git does not ignore this database. Add `.claude/memory.sqlite3*` to .gitignore."
        UNCLEANED = "Text saved by earlier versions has not been fully checked for credentials. Run `claude-memory redact`."

        def initialize(db_path, label)
          @db_path = db_path
          @label = label
        end

        def call
          return result(:ok, "no database") unless File.exist?(@db_path)

          warnings = [git_warning, (UNCLEANED unless cleaned?)].compact
          result(warnings.any? ? :warning : :ok, warnings.any? ? "needs attention" : "kept out of git, credentials redacted", warnings)
        rescue => e
          result(:error, "check failed: #{e.message}")
        end

        private

        def git_warning
          {tracked: TRACKED, exposed: EXPOSED}[Infrastructure::GitPrivacy.new(@db_path).status]
        end

        def cleaned?
          store = Store::SQLiteStore.new(@db_path)
          Sweep::SecretCleanup.new(store).complete?
        ensure
          store&.close
        end

        def result(status, message, warnings = [])
          {status: status, label: "#{@label}_privacy", message: "#{@label.capitalize} privacy: #{message}", details: {}, warnings: warnings}
        end
      end
    end
  end
end
