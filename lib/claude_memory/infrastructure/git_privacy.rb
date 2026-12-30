# frozen_string_literal: true

require "open3"

module ClaudeMemory
  module Infrastructure
    # Keeps a memory database, which holds session transcripts, out of git.
    class GitPrivacy
      # @param db_path [String] absolute path to the database
      def initialize(db_path)
        @dir = File.dirname(db_path)
        @name = File.basename(db_path)
      end

      # @return [Symbol] :tracked, :exposed (one `git add` from being committed),
      #   :ignored, or :outside when there is no repository
      def status
        return :outside unless git("rev-parse", "--is-inside-work-tree")
        return :tracked if git("ls-files", "--error-unmatch", "--", @name)

        git("check-ignore", "-q", "--", @name) ? :ignored : :exposed
      end

      # Ignores an exposed database through the repository's local exclude file,
      # which is never committed, so the project's own files stay as they are.
      # @return [Boolean] true when a rule was added
      def protect!
        return false unless status == :exposed

        exclude = File.expand_path(git("rev-parse", "--git-path", "info/exclude"), @dir)
        FileUtils.mkdir_p(File.dirname(exclude))
        File.write(exclude, "\n# claude-memory database: holds session transcripts\n/#{git("rev-parse", "--show-prefix")}#{@name}*\n", mode: "a")
        true
      rescue SystemCallError => e
        ClaudeMemory.logger.warn("GitPrivacy could not ignore #{@name}: #{e.message}")
        false
      end

      private

      # @return [String, nil] output, or nil when git fails or is not installed
      def git(*args)
        output, status = Open3.capture2(Configuration::GIT_ENV_SCRUB, "git", "-C", @dir, *args, err: File::NULL)
        status.success? ? output.strip : nil
      rescue SystemCallError
        nil
      end
    end
  end
end
