# frozen_string_literal: true

require "fileutils"
require "json"

module ClaudeMemory
  module History
    # A project's past conversations, as one text file per session that Claude
    # can search with its own tools.
    #
    # Lives inside the project because Claude Code blocks reads outside it. The
    # folder ignores itself in git, and only the owner can read it.
    class Archive
      FOLDER = "claude_memory/history"
      STATE_FILE = ".state.json"

      attr_reader :dir

      # @param db_path [String] the project database
      # @return [Archive, nil] nil unless the database is in a .claude folder
      def self.for_database(db_path)
        claude_dir = File.dirname(db_path)
        new(File.join(claude_dir, FOLDER)) if File.basename(claude_dir) == ".claude"
      end

      def initialize(dir)
        @dir = dir
      end

      # @return [Array<String>] file names, oldest first
      def files
        Dir.children(@dir).grep(/\A\d{4}-.*\.txt\z/).sort
      rescue Errno::ENOENT
        []
      end

      # Runs the block holding a lock, so that sessions ending together do not
      # overwrite each other's progress.
      # @yieldparam state [Hash] progress per session; changes are saved
      def update
        prepare
        File.open(File.join(@dir, STATE_FILE), File::RDWR | File::CREAT, 0o600) do |file|
          file.flock(File::LOCK_EX)
          state = parse(file.read)
          result = yield state
          file.rewind
          file.write(JSON.generate(state))
          file.truncate(file.pos)
          result
        end
      end

      # @param name [String] file name
      def append(name, text)
        File.open(File.join(@dir, name), "a", 0o600) { |file| file.write(text) }
      end

      # Makes the files readable from another folder of the same project, such as
      # a git worktree. Links share their content, so they stay current.
      # @param other [Archive]
      # @return [Integer] files added
      def mirror_to(other)
        missing = files - other.files
        other.prepare if missing.any?
        missing.each { |name| link(File.join(@dir, name), File.join(other.dir, name)) }
        missing.size
      end

      def prepare
        FileUtils.mkdir_p(@dir, mode: 0o700)
        write_once(File.join(File.dirname(@dir), ".gitignore"), "# Session history. Keep out of git.\n*\n")
        # Claude's Grep skips what git ignores, even when given the folder. This
        # brings the files back for a search of this folder, while searches of the
        # whole project, which never look inside, stay free of old conversations.
        write_once(File.join(@dir, ".ignore"), "*\n!*.txt\n")
      end

      private

      def write_once(path, text)
        File.write(path, text) unless File.exist?(path)
      end

      def link(from, to)
        File.link(from, to)
      rescue Errno::EXDEV, Errno::EPERM, NotImplementedError
        FileUtils.cp(from, to)
      rescue Errno::EEXIST
        nil
      end

      def parse(text)
        text.empty? ? {} : JSON.parse(text)
      rescue JSON::ParserError
        {}
      end
    end
  end
end
