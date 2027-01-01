# frozen_string_literal: true

module ClaudeMemory
  module Commands
    # Used to set up Git LFS for the project database. Removed in 0.14.4 because
    # the database holds full session transcripts. The name stays so that scripts
    # and old instructions get an explanation.
    class GitLfsCommand < BaseCommand
      MESSAGE = <<~TEXT
        This command has been removed. It helped commit .claude/memory.sqlite3, which
        holds full session transcripts, including any credentials a command printed.

        If you used it, stop tracking the file:
          git rm --cached .claude/memory.sqlite3 .claude/memory.sqlite3-shm .claude/memory.sqlite3-wal
          git lfs untrack ".claude/memory.sqlite3*"
          echo ".claude/memory.sqlite3*" >> .gitignore

        Removing it does not erase pushed history. Replace any credentials it held.
        To share knowledge with a team, commit the file that `claude-memory publish` writes.
      TEXT

      def call(_args)
        failure(MESSAGE)
      end
    end
  end
end
