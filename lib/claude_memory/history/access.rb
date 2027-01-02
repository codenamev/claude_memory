# frozen_string_literal: true

module ClaudeMemory
  module History
    # Tells Claude where a project's past conversations are, in a place the
    # session can read.
    #
    # Claude Code only allows reads below the folder a session started in. When
    # that is a git worktree or a subfolder, the archive is mirrored there.
    class Access
      # @param archive [Archive]
      # @param session_dir [String] folder the session started in
      def initialize(archive, session_dir:)
        @archive = archive
        @session_dir = File.expand_path(session_dir)
      end

      # @return [String, nil] a section for the session context
      def section
        files = @archive.files
        return if files.empty?

        <<~TEXT.chomp
          ## Past Conversations

          Past conversations about this project are available as text files in `#{readable_folder}` \
          (#{files.size} #{(files.size == 1) ? "session" : "sessions"}, #{span(files)}). Search them when a question may \
          depend on something discussed before. Give Grep that folder as its path, because searches of the whole \
          project skip it. File names start with the date, and newer statements replace older ones.
        TEXT
      end

      private

      def readable_folder
        return relative(@archive.dir) if below_session?(@archive.dir)

        local = Archive.new(File.join(@session_dir, ".claude", Archive::FOLDER))
        @archive.mirror_to(local)
        relative(local.dir)
      end

      def below_session?(dir) = File.expand_path(dir).start_with?("#{@session_dir}/")

      def relative(dir) = File.expand_path(dir).delete_prefix("#{@session_dir}/")

      def span(files)
        [files.first, files.last].map { |name| name[0, 10] }.uniq.join(" to ")
      end
    end
  end
end
